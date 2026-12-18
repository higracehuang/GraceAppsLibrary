#!/usr/bin/env python3
"""Sync canonical AdMob/mediation SKAdNetworkItems from GraceAppsLibrary into an app's Info.plist."""

import argparse
import json
import os
import plistlib
import sys
from pathlib import Path


ASSETS_PATH = Path(__file__).resolve().parent / "assets" / "skadnetwork_items.json"
EXCLUDED_DIR_SUFFIXES = ("Tests", "UITests", "Widget", "WidgetExtension", "Watch App")
EXCLUDED_DIRS = {".git", ".build", "DerivedData", "fastlane", "Marketing", "scripts", "Scripts"}


def load_canonical_identifiers() -> list[str]:
    with open(ASSETS_PATH, "r", encoding="utf-8") as f:
        data = json.load(f)
    return [str(x).strip() for x in data.get("skadnetwork_identifiers", []) if str(x).strip()]


def find_app_info_plists(root: Path) -> list[Path]:
    matches: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [
            d for d in dirnames
            if d not in EXCLUDED_DIRS and not d.endswith(EXCLUDED_DIR_SUFFIXES) and not d.startswith(".")
        ]
        if "Info.plist" in filenames:
            plist_path = Path(dirpath) / "Info.plist"
            try:
                with open(plist_path, "rb") as f:
                    plist = plistlib.load(f)
                if "GADApplicationIdentifier" in plist or "SKAdNetworkItems" in plist:
                    matches.append(plist_path)
            except Exception:
                continue
    return sorted(matches)


def sync_plist(plist_path: Path, canonical_ids: list[str], check_only: bool) -> int:
    with open(plist_path, "rb") as f:
        plist = plistlib.load(f)

    items = plist.get("SKAdNetworkItems", [])
    existing_ids = {
        item.get("SKAdNetworkIdentifier")
        for item in items
        if isinstance(item, dict) and item.get("SKAdNetworkIdentifier")
    }
    missing = [identifier for identifier in canonical_ids if identifier not in existing_ids]

    if not missing:
        print(f"✅ {plist_path}: all {len(canonical_ids)} SKAdNetwork identifiers present.")
        return 0

    if check_only:
        print(f"❌ {plist_path}: missing {len(missing)} SKAdNetwork identifier(s): {', '.join(missing)}")
        return 1

    for identifier in missing:
        items.append({"SKAdNetworkIdentifier": identifier})
    plist["SKAdNetworkItems"] = items

    with open(plist_path, "wb") as f:
        plistlib.dump(plist, f, sort_keys=False)

    print(f"✅ {plist_path}: added {len(missing)} SKAdNetwork identifier(s): {', '.join(missing)}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync canonical SKAdNetworkItems into Info.plist.")
    parser.add_argument("--root", type=Path, default=Path.cwd(), help="App repository root (default: cwd)")
    parser.add_argument("--plist", type=Path, help="Explicit Info.plist path")
    parser.add_argument("--check", action="store_true", help="Check only; exit 1 if any identifiers are missing")
    args = parser.parse_args()

    canonical_ids = load_canonical_identifiers()
    targets = [args.plist] if args.plist else find_app_info_plists(args.root.resolve())

    if not targets:
        print("⚠️ No app Info.plist with GADApplicationIdentifier or SKAdNetworkItems found.", file=sys.stderr)
        return 1

    exit_code = 0
    for target in targets:
        exit_code |= sync_plist(target, canonical_ids, args.check)
    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())
