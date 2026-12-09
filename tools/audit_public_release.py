#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
"""Automated leak, copyright, and safety audit for public open-source release."""
import argparse
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

FORBIDDEN_EXTS = {".ttf", ".otf", ".bin", ".zip", ".prg", ".sqlite", ".csv"}

FORBIDDEN_SUBSTRINGS = [
    ("B2B NDA pitch text", "Before " + "NDA"),
    ("B2B production pitch text", "Ready for JLY " + "Production"),
    ("B2B buyout pitch text", "One-Time " + "Buyout"),
    ("embedded base64 TTF font", "data:font/ttf;" + "base64"),
]

# Catch any BMW VIN (WBA/WBS/WBX/WBY/4US/5UX + 14 VIN chars), exempting synthetic test fixture
VIN_REGEX = re.compile(r"\b(?:WBA|WBS|WBX|WBY|4US|5UX)[A-HJ-NPR-Z0-9]{14}\b", re.IGNORECASE)
ALLOWED_TEST_VINS = {"WBAXX00000TEST001"}

# Catch local user home paths (/home/<user>)
HOME_PATH_REGEX = re.compile(r"/home/[a-z0-9._-]+", re.IGNORECASE)

TOP_LEVEL_SKIP_DIRS = {".git", ".venv", "dist", "build", "node_modules"}
SKIP_FILES = {
    "obd-daemon/bmw_obd_daemon_x86",
    "obd-daemon/bmw_obd_daemon_aarch64",
    "obd-daemon/shift_play_aarch64",
    "obd-daemon/shift_play_x86",
}


def load_extra_patterns(blocklist_path: Path | None) -> list[tuple[str, str]]:
    if not blocklist_path:
        return []
    if not blocklist_path.is_file():
        raise FileNotFoundError(f"Blocklist file not found: {blocklist_path}")
    extra = []
    for i, raw in enumerate(blocklist_path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        extra.append((f"extra blocklist line {i}", line))
    return extra


def should_skip(rel_path: Path) -> bool:
    rel = rel_path.as_posix()
    if rel in SKIP_FILES:
        return True
    parts = rel_path.parts
    if parts and parts[0] in TOP_LEVEL_SKIP_DIRS:
        return True
    if "__pycache__" in parts:
        return True
    return False


def main():
    ap = argparse.ArgumentParser(description="Audit public repository for leaks and forbidden files")
    ap.add_argument(
        "--blocklist",
        type=Path,
        default=Path(os.environ["AUDIT_BLOCKLIST_FILE"]) if os.environ.get("AUDIT_BLOCKLIST_FILE") else None,
        help="Optional local blocklist file (one forbidden token per line; never commit)",
    )
    args = ap.parse_args()

    extra_patterns = load_extra_patterns(args.blocklist)
    all_substrings = FORBIDDEN_SUBSTRINGS + extra_patterns
    failures = []

    for path in sorted(ROOT.rglob("*")):
        if not path.is_file():
            continue
        rel_path = path.relative_to(ROOT)
        if should_skip(rel_path):
            continue
        rel = rel_path.as_posix()

        ext = path.suffix.lower()
        if ext in FORBIDDEN_EXTS:
            failures.append(f"[FORBIDDEN EXT] {rel} ({ext})")
            continue

        if ext in {".png", ".wav"}:
            continue

        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            failures.append(f"[UNEXPECTED BINARY] {rel}")
            continue

        low = text.lower()
        for label, needle in all_substrings:
            if needle.lower() in low:
                failures.append(f"[FORBIDDEN STRING: {label}] {rel}")

        if rel.startswith("docs/") and ("EurostileLTW01" in text or "pirulen.ttf" in low):
            failures.append(f"[PROPRIETARY FONT REF IN DOCS] {rel}")

        for m in HOME_PATH_REGEX.finditer(text):
            failures.append(f"[LOCAL HOME PATH] {rel} ({m.group(0)})")

        for m in VIN_REGEX.finditer(text):
            if m.group(0).upper() not in ALLOWED_TEST_VINS:
                failures.append(f"[BMW VIN MATCH] {rel} ({m.group(0)})")

    if failures:
        sys.stderr.write("AUDIT FAILED:\n")
        for f in failures:
            sys.stderr.write(f"  - {f}\n")
        sys.exit(1)

    print("AUDIT PASSED: 0 leaks, 0 forbidden files, 0 vendor secrets")


if __name__ == "__main__":
    main()
