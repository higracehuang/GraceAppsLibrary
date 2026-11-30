#!/usr/bin/env python3
"""
sync_app_name.py (GraceAppsLibrary Shared App Name Synchronizer)

Reads localized app display names from an app's `InfoPlist.xcstrings` (`CFBundleDisplayName` / `CFBundleName`)
as the Single Source of Truth, and automatically propagates localized brand names into:
  1. `Localizable.xcstrings` (replaces the base English brand name in non-English translations
     where `CFBundleDisplayName` is localized, e.g. `ReadingClock` -> `读书计时器` in zh-Hans)
  2. `Watch*Widget/Localizable.xcstrings` and `Watch*App/InfoPlist.xcstrings`
  3. `fastlane/iaps/*.json` (localized IAP display names, e.g. `<LocalizedAppName> 专业版`)

Usage:
  python3 ../GraceAppsLibrary/scripts/sync_app_name.py --project-root . [--dry-run]
"""

import argparse
import json
import sys
from pathlib import Path
from typing import Dict, List, Optional, Tuple


def discover_infoplist_xcstrings(project_root: Path) -> Path:
    candidates = sorted(
        p for p in project_root.rglob("InfoPlist.xcstrings")
        if "DerivedData" not in p.parts
        and ".build" not in p.parts
        and not any("Watch" in part for part in p.parts)
    )
    if not candidates:
        raise FileNotFoundError(f"Could not find InfoPlist.xcstrings under {project_root}")
    return candidates[0]


def load_brand_names(infoplist_xcstrings_path: Path) -> Tuple[str, Dict[str, str]]:
    """
    Returns (canonical_en_name, {locale: localized_display_name}) from InfoPlist.xcstrings.
    """
    data = json.loads(infoplist_xcstrings_path.read_text(encoding="utf-8"))
    strings = data.get("strings", {})
    entry = strings.get("CFBundleDisplayName") or strings.get("CFBundleName") or {}
    locs = entry.get("localizations", {})

    names_by_locale: Dict[str, str] = {}
    for loc, loc_obj in locs.items():
        val = loc_obj.get("stringUnit", {}).get("value", "").strip()
        if val:
            names_by_locale[loc] = val

    source_lang = data.get("sourceLanguage", "en")
    canonical_name = names_by_locale.get(source_lang) or names_by_locale.get("en")
    if not canonical_name and names_by_locale:
        canonical_name = next(iter(names_by_locale.values()))
    if not canonical_name:
        raise ValueError(f"Could not determine canonical app name from {infoplist_xcstrings_path}")

    return canonical_name, names_by_locale


def is_cjk(text: str) -> bool:
    return any("\u4e00" <= ch <= "\u9fff" or "\u3040" <= ch <= "\u30ff" or "\uac00" <= ch <= "\ud7af" for ch in text)


def replace_brand_in_text(text: str, canonical_name: str, localized_name: str) -> str:
    """
    Replaces `canonical_name` with `localized_name` in translated UI copy,
    removing artificial Latin-to-CJK padding spaces when both the brand name
    and surrounding text are CJK, while keeping URLs intact.
    """
    if not text or canonical_name == localized_name or canonical_name not in text:
        return text

    result = text.replace(canonical_name, localized_name)
    if is_cjk(localized_name):
        # Clean up spaces added around an English brand name when embedded in CJK text
        # e.g. "使用 读书计时器 在" -> "使用读书计时器在", "读书计时器 专业版" -> "读书计时器专业版"
        import re
        cjk_char = r"[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]"
        escaped = re.escape(localized_name)
        result = re.sub(rf"({cjk_char})\s+({escaped})", r"\1\2", result)
        result = re.sub(rf"({escaped})\s+({cjk_char})", r"\1\2", result)
    return result


def sync_localizable_xcstrings(
    catalog_path: Path,
    canonical_name: str,
    names_by_locale: Dict[str, str],
    dry_run: bool,
) -> int:
    if not catalog_path.is_file():
        return 0

    raw_text = catalog_path.read_text(encoding="utf-8")
    data = json.loads(raw_text)
    strings = data.get("strings", {})
    updated_count = 0

    # If the canonical brand name itself is a key in the catalog (e.g. Watch widget or Share card),
    # ensure it has localizations for all locales in InfoPlist.xcstrings.
    if canonical_name in strings:
        entry = strings[canonical_name]
        if entry.get("shouldTranslate") is False:
            del entry["shouldTranslate"]
        locs = entry.setdefault("localizations", {})
        for loc, target_name in names_by_locale.items():
            current_val = locs.get(loc, {}).get("stringUnit", {}).get("value")
            if current_val != target_name:
                locs[loc] = {
                    "stringUnit": {
                        "state": "translated",
                        "value": target_name,
                    }
                }
                updated_count += 1

    # For all other keys, replace `canonical_name` in locales where `localized_name != canonical_name`
    for key, entry in strings.items():
        if key == canonical_name:
            continue
        locs = entry.get("localizations", {})
        for loc, loc_obj in locs.items():
            target_name = names_by_locale.get(loc)
            if not target_name or target_name == canonical_name:
                continue
            string_unit = loc_obj.get("stringUnit")
            if not string_unit:
                continue
            old_val = string_unit.get("value", "")
            if canonical_name in old_val:
                new_val = replace_brand_in_text(old_val, canonical_name, target_name)
                if new_val != old_val:
                    string_unit["value"] = new_val
                    updated_count += 1

    if updated_count > 0 and not dry_run:
        # Preserve formatting style (2-space indentation)
        formatted = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
        catalog_path.write_text(formatted, encoding="utf-8")

    return updated_count


def sync_fastlane_iaps(
    project_root: Path,
    canonical_name: str,
    names_by_locale: Dict[str, str],
    dry_run: bool,
) -> int:
    iaps_dir = project_root / "fastlane" / "iaps"
    if not iaps_dir.is_dir():
        return 0

    updated_files = 0
    for json_file in sorted(iaps_dir.glob("*.json")):
        data = json.loads(json_file.read_text(encoding="utf-8"))
        locs = data.get("localizations", {})
        changed = False
        for loc, entry in locs.items():
            # Map fastlane locale (e.g. de-DE, zh-Hans) to InfoPlist locale key
            target_name = names_by_locale.get(loc) or names_by_locale.get(loc.split("-")[0])
            if not target_name or target_name == canonical_name:
                continue
            for field in ("name", "description"):
                old_val = entry.get(field, "")
                if canonical_name in old_val:
                    new_val = replace_brand_in_text(old_val, canonical_name, target_name)
                    if new_val != old_val:
                        entry[field] = new_val
                        changed = True
        if changed:
            updated_files += 1
            if not dry_run:
                formatted = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
                json_file.write_text(formatted, encoding="utf-8")

    return updated_files


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Synchronize localized app brand names from InfoPlist.xcstrings across string catalogs and IAP metadata."
    )
    parser.add_argument("--project-root", default=".", help="Path to the app project root (default: .)")
    parser.add_argument("--infoplist-xcstrings", help="Optional explicit path to InfoPlist.xcstrings")
    parser.add_argument("--dry-run", action="store_true", help="Report changes without modifying files")
    args = parser.parse_args()

    project_root = Path(args.project_root).resolve()
    infoplist_path = (
        (project_root / args.infoplist_xcstrings)
        if args.infoplist_xcstrings
        else discover_infoplist_xcstrings(project_root)
    )

    canonical_name, names_by_locale = load_brand_names(infoplist_path)
    print(f"🏷️  Canonical App Name: {canonical_name} (from {infoplist_path.relative_to(project_root)})")
    for loc, name in sorted(names_by_locale.items()):
        marker = " (localized)" if name != canonical_name else ""
        print(f"   • {loc:8}: {name}{marker}")

    catalogs = sorted(
        p for p in project_root.rglob("Localizable.xcstrings")
        if "DerivedData" not in p.parts and ".build" not in p.parts
    )

    total_strings_updated = 0
    for catalog in catalogs:
        count = sync_localizable_xcstrings(catalog, canonical_name, names_by_locale, dry_run=args.dry_run)
        rel = catalog.relative_to(project_root)
        if count > 0:
            verb = "Would update" if args.dry_run else "Updated"
            print(f"  ✅ {verb} {count} localized string(s) in {rel}")
        else:
            print(f"  ✓  {rel} is already in sync")
        total_strings_updated += count

    iap_updates = sync_fastlane_iaps(project_root, canonical_name, names_by_locale, dry_run=args.dry_run)
    if iap_updates > 0:
        verb = "Would update" if args.dry_run else "Updated"
        print(f"  ✅ {verb} {iap_updates} Fastlane IAP JSON file(s) under fastlane/iaps/")

    if args.dry_run:
        print(f"\n🏃 [dry-run] {total_strings_updated} string(s) and {iap_updates} IAP config(s) would be updated.")
    else:
        print(f"\n🎉 App brand name sync complete ({total_strings_updated} string(s), {iap_updates} IAP config(s) updated).")


if __name__ == "__main__":
    main()
