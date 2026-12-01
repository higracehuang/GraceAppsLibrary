#!/usr/bin/env python3
"""
trigger_xcode_cloud.py (GraceAppsLibrary Shared Xcode Cloud Trigger)

Triggers an Xcode Cloud build via the App Store Connect API (`POST /v1/ciBuildRuns`)
using zero third-party Python dependencies (Python 3 stdlib + system `openssl`).

Authentication environment variables (same as Fastlane / GitHub Actions):
  ASC_KEY_ID           App Store Connect API Key ID
  ASC_ISSUER_ID        App Store Connect Issuer ID
  ASC_PRIVATE_KEY      Raw PEM contents OR base64-encoded PEM of the .p8 key
  ASC_PRIVATE_KEY_PATH Optional alternative to ASC_PRIVATE_KEY: path to AuthKey_*.p8

Usage:
  # Auto-detect bundle ID from fastlane/Appfile or *.xcodeproj and trigger a clean build
  python3 ../GraceAppsLibrary/scripts/trigger_xcode_cloud.py

  # List available Xcode Cloud workflows for the app
  python3 ../GraceAppsLibrary/scripts/trigger_xcode_cloud.py --list

  # Trigger a specific workflow and branch/tag, wait for completion, and fail on warnings
  python3 ../GraceAppsLibrary/scripts/trigger_xcode_cloud.py \
      --workflow "Release" --ref main --wait --fail-on-warnings
"""

import argparse
import base64
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

ASC_BASE_URL = "https://api.appstoreconnect.apple.com"
JWT_LIFETIME_SECONDS = 1140  # 19 minutes (Apple max is 20 minutes)
JWT_REFRESH_SECONDS = 900    # Refresh after 15 minutes during --wait polling


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _read_der_length(buf: bytes, offset: int) -> Tuple[int, int]:
    first = buf[offset]
    offset += 1
    if first < 0x80:
        return first, offset
    num_bytes = first & 0x7F
    if num_bytes == 0 or offset + num_bytes > len(buf):
        raise ValueError("Invalid DER length encoding")
    length = int.from_bytes(buf[offset : offset + num_bytes], "big")
    return length, offset + num_bytes


def der_ecdsa_to_p1363(der_sig: bytes, coord_size: int = 32) -> bytes:
    """Convert an ASN.1 DER ECDSA signature into raw IEEE P1363 (r || s) bytes for JWT ES256."""
    if not der_sig or der_sig[0] != 0x30:
        raise ValueError("Expected ASN.1 SEQUENCE (0x30) in ECDSA signature")
    seq_len, offset = _read_der_length(der_sig, 1)
    if offset + seq_len > len(der_sig):
        raise ValueError("Truncated ASN.1 SEQUENCE in ECDSA signature")

    coords: List[bytes] = []
    for _ in range(2):
        if offset >= len(der_sig) or der_sig[offset] != 0x02:
            raise ValueError("Expected ASN.1 INTEGER (0x02) in ECDSA signature")
        int_len, offset = _read_der_length(der_sig, offset + 1)
        if offset + int_len > len(der_sig):
            raise ValueError("Truncated ASN.1 INTEGER in ECDSA signature")
        raw = der_sig[offset : offset + int_len].lstrip(b"\x00")
        offset += int_len
        if len(raw) > coord_size:
            raise ValueError(f"ECDSA coordinate too large ({len(raw)} > {coord_size} bytes)")
        coords.append(raw.rjust(coord_size, b"\x00"))

    return coords[0] + coords[1]


def load_private_key_pem() -> str:
    key_path = os.environ.get("ASC_PRIVATE_KEY_PATH", "").strip()
    if key_path:
        path = Path(key_path).expanduser()
        if not path.is_file():
            raise RuntimeError(f"ASC_PRIVATE_KEY_PATH does not exist: {path}")
        raw = path.read_text(encoding="utf-8").strip()
    else:
        raw = os.environ.get("ASC_PRIVATE_KEY", "").strip()

    if not raw:
        raise RuntimeError(
            "Missing ASC_PRIVATE_KEY (or ASC_PRIVATE_KEY_PATH). "
            "Set ASC_KEY_ID, ASC_ISSUER_ID, and ASC_PRIVATE_KEY (raw or base64 PEM)."
        )

    # Support escaped newlines from single-line env files
    if "\\n" in raw and "\n" not in raw:
        raw = raw.replace("\\n", "\n")

    if "BEGIN PRIVATE KEY" not in raw:
        try:
            decoded = base64.b64decode(raw).decode("utf-8").strip()
        except Exception as exc:
            raise RuntimeError(
                "ASC_PRIVATE_KEY is neither a PEM private key nor valid base64."
            ) from exc
        if "BEGIN PRIVATE KEY" not in decoded:
            raise RuntimeError("Decoded ASC_PRIVATE_KEY does not look like a PEM private key.")
        raw = decoded

    return raw + "\n"


def generate_asc_jwt(key_id: str, issuer_id: str, private_key_pem: str) -> str:
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {
        "iss": issuer_id,
        "iat": now,
        "exp": now + JWT_LIFETIME_SECONDS,
        "aud": "appstoreconnect-v1",
    }
    signing_input = (
        f"{b64url(json.dumps(header, separators=(',', ':')).encode('utf-8'))}."
        f"{b64url(json.dumps(payload, separators=(',', ':')).encode('utf-8'))}"
    ).encode("ascii")

    fd, tmp_path = tempfile.mkstemp(prefix="asc_key_", suffix=".p8")
    try:
        os.chmod(tmp_path, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(private_key_pem)

        proc = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", tmp_path],
            input=signing_input,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        if proc.returncode != 0:
            err = proc.stderr.decode("utf-8", errors="replace").strip()
            raise RuntimeError(f"openssl failed to sign ASC JWT: {err}")
    finally:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass

    raw_sig = der_ecdsa_to_p1363(proc.stdout, coord_size=32)
    return f"{signing_input.decode('ascii')}.{b64url(raw_sig)}"


class ASCClient:
    def __init__(self, key_id: str, issuer_id: str, private_key_pem: str) -> None:
        self.key_id = key_id
        self.issuer_id = issuer_id
        self.private_key_pem = private_key_pem
        self._token: Optional[str] = None
        self._token_created_at: float = 0.0

    def _get_token(self) -> str:
        now = time.time()
        if not self._token or (now - self._token_created_at) >= JWT_REFRESH_SECONDS:
            self._token = generate_asc_jwt(self.key_id, self.issuer_id, self.private_key_pem)
            self._token_created_at = now
        return self._token

    def request(
        self,
        method: str,
        path_or_url: str,
        params: Optional[Dict[str, str]] = None,
        body: Optional[Dict[str, Any]] = None,
    ) -> Dict[str, Any]:
        if path_or_url.startswith("http://") or path_or_url.startswith("https://"):
            url = path_or_url
        else:
            url = f"{ASC_BASE_URL}{path_or_url}"
            if params:
                url = f"{url}?{urllib.parse.urlencode(params)}"

        headers = {
            "Authorization": f"Bearer {self._get_token()}",
            "Accept": "application/json",
        }
        data: Optional[bytes] = None
        if body is not None:
            headers["Content-Type"] = "application/json"
            data = json.dumps(body).encode("utf-8")

        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as exc:
            err_body = exc.read().decode("utf-8", errors="replace")
            detail = err_body
            try:
                parsed = json.loads(err_body)
                errors = parsed.get("errors", [])
                if errors:
                    detail = "; ".join(
                        f"{e.get('status', exc.code)} {e.get('title', '')}: {e.get('detail', '')}".strip()
                        for e in errors
                    )
            except Exception:
                pass
            raise RuntimeError(f"ASC API {method} {url} failed ({exc.code}): {detail}") from exc

    def get_all(self, path: str, params: Optional[Dict[str, str]] = None) -> List[Dict[str, Any]]:
        items: List[Dict[str, Any]] = []
        resp = self.request("GET", path, params=params)
        items.extend(resp.get("data", []))
        next_url = (resp.get("links") or {}).get("next")
        while next_url:
            resp = self.request("GET", next_url)
            items.extend(resp.get("data", []))
            next_url = (resp.get("links") or {}).get("next")
        return items


def detect_bundle_id(project_root: Path) -> Optional[str]:
    # 1. fastlane/Appfile (most reliable across Grace apps)
    appfile = project_root / "fastlane" / "Appfile"
    if appfile.is_file():
        content = appfile.read_text(encoding="utf-8", errors="replace")
        match = re.search(r'app_identifier\s*\(?\s*["\']([^"\']+)["\']', content)
        if match:
            return match.group(1).strip()

    # 2. Fallback: *.xcodeproj/project.pbxproj
    for pbxproj in sorted(project_root.glob("*.xcodeproj/project.pbxproj")):
        content = pbxproj.read_text(encoding="utf-8", errors="replace")
        candidates = re.findall(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*"?([A-Za-z0-9._-]+)"?\s*;', content)
        # Prefer shortest non-test/non-extension bundle ID (main app target)
        filtered = [
            c for c in candidates
            if "$" not in c
            and not any(
                suffix in c.lower()
                for suffix in ("tests", "uitests", "widget", "watchkit", "extension", "share")
            )
        ]
        if filtered:
            return min(filtered, key=len)
        if candidates:
            return candidates[0]

    return None


def resolve_app(client: ASCClient, bundle_id: str) -> Tuple[str, str]:
    apps = client.get_all("/v1/apps", params={"filter[bundleId]": bundle_id})
    if not apps:
        raise RuntimeError(f"No app found in App Store Connect with bundle ID '{bundle_id}'.")
    app = apps[0]
    return app["id"], (app.get("attributes") or {}).get("name", bundle_id)


def resolve_ci_product(client: ASCClient, app_id: str, bundle_id: str) -> Dict[str, Any]:
    products = client.get_all("/v1/ciProducts", params={"filter[app]": app_id})
    if not products:
        raise RuntimeError(
            f"No Xcode Cloud product (ciProduct) found for app '{bundle_id}' (id={app_id}). "
            "Has Xcode Cloud been set up for this app?"
        )
    return products[0]


def resolve_workflow(
    workflows: List[Dict[str, Any]],
    selector: Optional[str],
    include_disabled: bool,
) -> Dict[str, Any]:
    if selector:
        for wf in workflows:
            if wf["id"] == selector:
                return wf
        lower = selector.lower()
        name_matches = [
            wf for wf in workflows
            if (wf.get("attributes") or {}).get("name", "").lower() == lower
        ]
        if len(name_matches) == 1:
            return name_matches[0]
        if len(name_matches) > 1:
            ids = ", ".join(wf["id"] for wf in name_matches)
            raise RuntimeError(
                f"Multiple workflows named '{selector}' found ({ids}). Pass the workflow ID instead."
            )
        available = ", ".join(
            f"{(wf.get('attributes') or {}).get('name', '?')} ({wf['id']})" for wf in workflows
        )
        raise RuntimeError(
            f"Workflow '{selector}' not found. Available workflows: {available or '(none)'}"
        )

    candidates = workflows if include_disabled else [
        wf for wf in workflows if (wf.get("attributes") or {}).get("isEnabled", False)
    ]
    if len(candidates) == 1:
        return candidates[0]
    if not candidates:
        raise RuntimeError("No enabled Xcode Cloud workflows found for this app.")

    listing = "\n".join(
        f"  - {(wf.get('attributes') or {}).get('name', '?')}  (id: {wf['id']})"
        for wf in candidates
    )
    raise RuntimeError(
        "Multiple enabled Xcode Cloud workflows found. Specify one with --workflow:\n" + listing
    )


def resolve_git_reference(client: ASCClient, workflow_id: str, ref_name: str) -> Dict[str, Any]:
    repo_resp = client.request("GET", f"/v1/ciWorkflows/{workflow_id}/repository")
    repo_data = repo_resp.get("data")
    if not repo_data or not repo_data.get("id"):
        raise RuntimeError(f"Could not find SCM repository for workflow {workflow_id}.")
    repo_id = repo_data["id"]

    refs = client.get_all(f"/v1/scmRepositories/{repo_id}/gitReferences", params={"limit": "200"})
    active_refs = [r for r in refs if not (r.get("attributes") or {}).get("isDeleted", False)]

    # 1. Exact canonicalName match (e.g. refs/heads/main or refs/tags/release-1.0.0)
    for r in active_refs:
        if (r.get("attributes") or {}).get("canonicalName") == ref_name:
            return r

    # 2. Exact short name match (prefer BRANCH over TAG if both exist)
    matches = [r for r in active_refs if (r.get("attributes") or {}).get("name") == ref_name]
    if len(matches) == 1:
        return matches[0]
    if len(matches) > 1:
        branches = [r for r in matches if (r.get("attributes") or {}).get("kind") == "BRANCH"]
        if len(branches) == 1:
            return branches[0]
        canon = ", ".join((r.get("attributes") or {}).get("canonicalName", r["id"]) for r in matches)
        raise RuntimeError(
            f"Git reference '{ref_name}' is ambiguous ({canon}). "
            "Pass the full canonical name (e.g. refs/heads/... or refs/tags/...)."
        )

    sample = ", ".join((r.get("attributes") or {}).get("name", "?") for r in active_refs[:15])
    raise RuntimeError(
        f"Git reference '{ref_name}' not found in Xcode Cloud SCM repository. "
        f"Sample refs: {sample or '(none)'}"
    )


def write_github_outputs(outputs: Dict[str, str], summary_md: Optional[str] = None) -> None:
    gh_out = os.environ.get("GITHUB_OUTPUT")
    if gh_out:
        with open(gh_out, "a", encoding="utf-8") as f:
            for k, v in outputs.items():
                f.write(f"{k}={v}\n")

    gh_summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if gh_summary and summary_md:
        with open(gh_summary, "a", encoding="utf-8") as f:
            f.write(summary_md + "\n")


def wait_for_build(
    client: ASCClient,
    run_id: str,
    poll_interval: int,
    timeout: int,
    fail_on_warnings: bool,
) -> int:
    start = time.time()
    last_state = None
    run_attrs: Dict[str, Any] = {}

    while True:
        resp = client.request("GET", f"/v1/ciBuildRuns/{run_id}")
        run_attrs = (resp.get("data") or {}).get("attributes") or {}
        progress = run_attrs.get("executionProgress", "UNKNOWN")
        status = run_attrs.get("completionStatus")
        elapsed = int(time.time() - start)

        state = (progress, status)
        if state != last_state:
            print(f"[{elapsed:4d}s] progress={progress}" + (f" status={status}" if status else ""), flush=True)
            last_state = state

        if progress == "COMPLETE":
            break
        if elapsed >= timeout:
            print(f"Timed out after {timeout}s waiting for Xcode Cloud build {run_id}.", file=sys.stderr)
            return 2

        time.sleep(poll_interval)

    completion_status = run_attrs.get("completionStatus", "UNKNOWN")
    counts = run_attrs.get("issueCounts") or {}
    errors = counts.get("errors", 0) or 0
    warnings = counts.get("warnings", 0) or 0
    analyzer_warnings = counts.get("analyzerWarnings", 0) or 0
    test_failures = counts.get("testFailures", 0) or 0

    print(
        f"\nBuild complete: status={completion_status} "
        f"(errors={errors}, warnings={warnings}, analyzerWarnings={analyzer_warnings}, testFailures={test_failures})"
    )

    # Print per-action summary and any issues
    actions = client.get_all(f"/v1/ciBuildRuns/{run_id}/actions", params={"limit": "200"})
    for action in actions:
        a_attrs = action.get("attributes") or {}
        a_name = a_attrs.get("name", action["id"])
        a_status = a_attrs.get("completionStatus", a_attrs.get("executionProgress", "?"))
        a_counts = a_attrs.get("issueCounts") or {}
        a_err = a_counts.get("errors", 0) or 0
        a_warn = a_counts.get("warnings", 0) or 0
        a_ana = a_counts.get("analyzerWarnings", 0) or 0
        print(f"  - {a_name}: {a_status} (errors={a_err}, warnings={a_warn}, analyzer={a_ana})")

        if a_err or a_warn or a_ana:
            issues = client.get_all(f"/v1/ciBuildActions/{action['id']}/issues", params={"limit": "200"})
            for issue in issues:
                i_attrs = issue.get("attributes") or {}
                itype = i_attrs.get("issueType", "ISSUE")
                msg = i_attrs.get("message", "").strip()
                src = i_attrs.get("fileSource") or {}
                loc = ""
                if src.get("path"):
                    loc = f"{src['path']}:{src.get('lineNumber', '')} "
                print(f"      [{itype}] {loc}{msg}")

    if completion_status != "SUCCEEDED":
        return 1
    if fail_on_warnings and (warnings > 0 or analyzer_warnings > 0):
        print("Failing because --fail-on-warnings is set and warnings were reported.", file=sys.stderr)
        return 1
    return 0


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Trigger an Xcode Cloud build via the App Store Connect API."
    )
    parser.add_argument(
        "--project-root",
        default=".",
        help="App project root used to auto-detect bundle ID (default: current directory).",
    )
    parser.add_argument(
        "--bundle-id",
        default="",
        help="App bundle identifier (auto-detected from fastlane/Appfile or *.xcodeproj if omitted).",
    )
    parser.add_argument(
        "--workflow",
        default="Release",
        help="Xcode Cloud workflow name or ID (default: Release; pass '' to auto-select if only one enabled).",
    )
    parser.add_argument(
        "--ref",
        default="main",
        help="Git branch or tag name (default: main; pass '' to use workflow default).",
    )
    parser.add_argument(
        "--clean",
        dest="clean",
        action="store_true",
        default=True,
        help="Request a clean build (default: true).",
    )
    parser.add_argument(
        "--no-clean",
        dest="clean",
        action="store_false",
        help="Allow Xcode Cloud to reuse build caches.",
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="List available Xcode Cloud workflows for the app and exit without starting a build.",
    )
    parser.add_argument(
        "--include-disabled",
        action="store_true",
        help="Include disabled workflows when auto-selecting.",
    )
    parser.add_argument(
        "--wait",
        action="store_true",
        help="Poll until the build finishes and print warnings/errors (recommended for local runs).",
    )
    parser.add_argument(
        "--fail-on-warnings",
        action="store_true",
        help="With --wait, exit non-zero if any compiler or analyzer warnings are reported.",
    )
    parser.add_argument(
        "--poll-interval",
        type=int,
        default=20,
        help="Seconds between status polls when --wait is set (default: 20).",
    )
    parser.add_argument(
        "--timeout",
        type=int,
        default=3600,
        help="Max seconds to wait when --wait is set (default: 3600).",
    )
    return parser.parse_args(argv)


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)

    key_id = os.environ.get("ASC_KEY_ID", "").strip()
    issuer_id = os.environ.get("ASC_ISSUER_ID", "").strip()
    if not key_id or not issuer_id:
        print(
            "Error: Missing required environment variables: ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY",
            file=sys.stderr,
        )
        return 1

    try:
        private_key_pem = load_private_key_pem()
    except RuntimeError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    bundle_id = args.bundle_id.strip() or detect_bundle_id(Path(args.project_root).resolve())
    if not bundle_id:
        print(
            "Error: Could not auto-detect bundle ID. Pass --bundle-id explicitly.",
            file=sys.stderr,
        )
        return 1

    client = ASCClient(key_id, issuer_id, private_key_pem)

    try:
        app_id, app_name = resolve_app(client, bundle_id)
        product = resolve_ci_product(client, app_id, bundle_id)
        product_id = product["id"]
        workflows = client.get_all(f"/v1/ciProducts/{product_id}/workflows", params={"limit": "200"})

        if args.list:
            print(f"Xcode Cloud workflows for {app_name} ({bundle_id}, app_id={app_id}):")
            if not workflows:
                print("  (none)")
            for wf in workflows:
                attrs = wf.get("attributes") or {}
                enabled = "enabled" if attrs.get("isEnabled") else "disabled"
                clean = "clean" if attrs.get("clean") else "cached"
                print(f"  - {attrs.get('name', '?')}  [{enabled}, {clean}]  id={wf['id']}")
            return 0

        workflow = resolve_workflow(workflows, args.workflow.strip() or None, args.include_disabled)
        workflow_id = workflow["id"]
        workflow_name = (workflow.get("attributes") or {}).get("name", workflow_id)

        relationships: Dict[str, Any] = {
            "workflow": {"data": {"type": "ciWorkflows", "id": workflow_id}}
        }
        resolved_ref_display = "(workflow default)"
        if args.ref.strip():
            git_ref = resolve_git_reference(client, workflow_id, args.ref.strip())
            relationships["sourceBranchOrTag"] = {
                "data": {"type": "scmGitReferences", "id": git_ref["id"]}
            }
            resolved_ref_display = (git_ref.get("attributes") or {}).get("canonicalName", args.ref.strip())

        payload = {
            "data": {
                "type": "ciBuildRuns",
                "attributes": {"clean": bool(args.clean)},
                "relationships": relationships,
            }
        }

        resp = client.request("POST", "/v1/ciBuildRuns", body=payload)
        run_data = resp.get("data") or {}
        run_id = run_data.get("id", "")
        run_attrs = run_data.get("attributes") or {}
        build_number = str(run_attrs.get("number", ""))
        builds_url = f"https://appstoreconnect.apple.com/apps/{app_id}/ci/builds"

        print(f"Started Xcode Cloud build for {app_name} ({bundle_id})")
        print(f"  Workflow:     {workflow_name} ({workflow_id})")
        print(f"  Ref:          {resolved_ref_display}")
        print(f"  Clean build:  {args.clean}")
        print(f"  Build run ID: {run_id}")
        if build_number:
            print(f"  Build number: #{build_number}")
        print(f"  ASC Builds:   {builds_url}")

        summary_md = (
            f"### Xcode Cloud Build Triggered\n\n"
            f"| Field | Value |\n| --- | --- |\n"
            f"| App | `{app_name}` (`{bundle_id}`) |\n"
            f"| Workflow | `{workflow_name}` |\n"
            f"| Ref | `{resolved_ref_display}` |\n"
            f"| Clean | `{args.clean}` |\n"
            f"| Build Run ID | `{run_id}` |\n"
            f"| Build Number | `{build_number or 'pending'}` |\n"
            f"| App Store Connect | [Open Xcode Cloud Builds]({builds_url}) |\n"
        )
        write_github_outputs(
            {
                "build_run_id": run_id,
                "build_number": build_number,
                "workflow_id": workflow_id,
                "workflow_name": workflow_name,
                "app_id": app_id,
                "builds_url": builds_url,
            },
            summary_md=summary_md,
        )

        if args.wait:
            return wait_for_build(
                client,
                run_id=run_id,
                poll_interval=args.poll_interval,
                timeout=args.timeout,
                fail_on_warnings=args.fail_on_warnings,
            )

        return 0
    except RuntimeError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
