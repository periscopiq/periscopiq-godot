#!/usr/bin/env python3
"""Reject SDK APIs that can persist device state or collect identifiers."""

import argparse
import re
import sys
from pathlib import Path


FORBIDDEN = (
    (
        r"\b(?:File|FileAccess|ConfigFile|DirAccess|Directory|ResourceSaver)\b|"
        r"\buser://|\bOS\s*\.\s*get_user_data_dir\b|"
        r"\bProjectSettings\s*\.\s*save_custom\b",
        "Godot file storage",
    ),
    (
        r"\b(?:UserDefaults|SharedPreferences|localStorage|sessionStorage|"
        r"IndexedDB|PlayerPrefs|AsyncStorage|Keychain|CookieStore|"
        r"HTTPCookieStorage|Cookies?)\b|"
        r"\bdocument\s*\.\s*cookie\b",
        "device/browser storage",
    ),
    (
        r"\b(?:get_unique_id|get_device_id|get_idfa|get_gaid|get_ip_address|"
        r"get_local_addresses|get_identifier_for_vendor|identifier_for_vendor|"
        r"identifierForVendor|IDFV|IDFA|GAID|AAID|advertising_id|device_id|"
        r"vendor_id|fingerprint|ip_address)\b",
        "device, advertising, fingerprint, or IP-derived data",
    ),
)
SOURCE_SUFFIXES = {".c", ".cpp", ".cs", ".gd", ".h", ".java", ".js", ".kt", ".m", ".mm", ".rs", ".swift", ".ts"}


def scan_tree(root: Path) -> list[str]:
    violations = []
    if not root.is_dir():
        return [f"{root}: SDK source directory does not exist"]
    for path in sorted(path for path in root.rglob("*") if path.suffix.lower() in SOURCE_SUFFIXES):
        source = path.read_text(encoding="utf-8")
        for line_number, line in enumerate(source.splitlines(), start=1):
            for pattern, reason in FORBIDDEN:
                if re.search(pattern, line, flags=re.IGNORECASE):
                    violations.append(f"{path}:{line_number}: forbidden {reason}")
    return violations


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parents[1] / "addons" / "periscopiq",
        help="SDK source tree to scan",
    )
    args = parser.parse_args()
    violations = scan_tree(args.root)
    if violations:
        print("\n".join(violations), file=sys.stderr)
        return 1
    print("Storage-free SDK guard passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
