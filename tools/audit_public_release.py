#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
"""Automated leak, copyright, and safety audit for public open-source release."""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

FORBIDDEN_EXTS = {".ttf", ".otf", ".bin", ".zip", ".prg", ".sqlite", ".csv"}
MAX_VIDEO_BYTES = 15 * 1024 * 1024
MAX_POSTER_BYTES = 2 * 1024 * 1024
FORBIDDEN_VIDEO_TAG_KEYS = (
    "location",
    "honor",
    "apple",
    "quicktime",
    "make",
    "model",
    "manufacturer",
    "creation_time",
    "creationdate",
    "xyz",
)

# Catch any BMW VIN (WBA/WBS/WBX/WBY/4US/5UX + 14 VIN chars), exempting synthetic test fixture
VIN_REGEX = re.compile(r"\b(?:WBA|WBS|WBX|WBY|4US|5UX)[A-HJ-NPR-Z0-9]{14}\b", re.IGNORECASE)
ALLOWED_TEST_VINS = {"WBAXX00000TEST001"}

# Catch local user home paths (/home/<user>)
HOME_PATH_REGEX = re.compile(r"/home/[a-z0-9._-]+", re.IGNORECASE)

FORBIDDEN_SUBSTRINGS = [
    ("B2B NDA pitch text", "Before " + "NDA"),
    ("B2B production pitch text", "Ready for JLY " + "Production"),
    ("B2B buyout pitch text", "One-Time " + "Buyout"),
    ("embedded base64 TTF font", "data:font/ttf;" + "base64"),
]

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


def scan_text_for_leaks(text: str, rel: str, all_substrings: list[tuple[str, str]], failures: list[str]):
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


def check_public_poster(path: Path, rel: str, all_substrings: list[tuple[str, str]], failures: list[str]):
    data = path.read_bytes()
    if len(data) == 0 or len(data) > MAX_POSTER_BYTES or not data.startswith(b"\xff\xd8"):
        failures.append(f"[INVALID POSTER JPG] {rel} (size={len(data)})")
        return

    i = 2
    n = len(data)
    while i + 1 < n:
        if data[i] != 0xFF:
            break
        while i + 1 < n and data[i + 1] == 0xFF:
            i += 1
        if i + 1 >= n:
            break
        marker = data[i + 1]
        if marker in (0xDA, 0xD9):  # SOS or EOI
            break
        if marker == 0x00 or (0xD0 <= marker <= 0xD7):
            i += 2
            continue
        if i + 3 >= n:
            failures.append(f"[TRUNCATED POSTER JPG] {rel}")
            return
        seg_len = int.from_bytes(data[i + 2 : i + 4], "big")
        if seg_len < 2 or i + 2 + seg_len > n:
            failures.append(f"[MALFORMED POSTER JPG] {rel}")
            return
        if 0xE1 <= marker <= 0xEF:
            failures.append(f"[POSTER HAS METADATA MARKER 0x{marker:02X}] {rel}")
        elif marker == 0xFE:
            com_txt = data[i + 4 : i + 2 + seg_len].decode("utf-8", errors="replace")
            scan_text_for_leaks(com_txt, rel, all_substrings, failures)
        i += 2 + seg_len


def check_public_video(
    path: Path,
    rel: str,
    all_substrings: list[tuple[str, str]],
    allow_no_ffprobe: bool,
    failures: list[str],
):
    size = path.stat().st_size
    if size == 0:
        failures.append(f"[EMPTY VIDEO] {rel}")
        return
    if size > MAX_VIDEO_BYTES:
        failures.append(f"[VIDEO TOO LARGE: {size} bytes > {MAX_VIDEO_BYTES}] {rel}")

    ffprobe_bin = shutil.which("ffprobe")
    if not ffprobe_bin:
        if not allow_no_ffprobe:
            failures.append(f"[FFPROBE MISSING] cannot verify audio/metadata for {rel}")
        return

    try:
        res = subprocess.run(
            [
                ffprobe_bin,
                "-v",
                "error",
                "-show_entries",
                "stream=index,codec_type:stream_tags:format_tags:chapters",
                "-of",
                "json",
                str(path),
            ],
            capture_output=True,
            text=True,
            timeout=15,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        failures.append(f"[FFPROBE ERROR] {rel}: {exc}")
        return

    if res.returncode != 0:
        failures.append(f"[FFPROBE FAILED] {rel} (rc={res.returncode}): {res.stderr.strip()}")
        return

    try:
        info = json.loads(res.stdout)
    except json.JSONDecodeError as exc:
        failures.append(f"[FFPROBE BAD JSON] {rel}: {exc}")
        return

    streams = info.get("streams")
    if not isinstance(streams, list) or len(streams) == 0:
        failures.append(f"[VIDEO HAS NO STREAMS] {rel}")
        return

    for s in streams:
        ctype = s.get("codec_type")
        if ctype == "audio":
            failures.append(f"[VIDEO HAS AUDIO STREAM] {rel}")
        elif ctype != "video":
            failures.append(f"[VIDEO HAS UNEXPECTED STREAM: {ctype}] {rel}")

    chapters = info.get("chapters") or []
    if chapters:
        failures.append(f"[VIDEO HAS CHAPTERS ({len(chapters)})] {rel}")

    tag_dicts = [("format", info.get("format", {}).get("tags", {}) or {})]
    for idx, s in enumerate(streams):
        tag_dicts.append((f"stream[{idx}]", s.get("tags", {}) or {}))

    for scope, tags in tag_dicts:
        for k, v in tags.items():
            kl = str(k).lower()
            vl = str(v).lower()
            if any(bad in kl or bad in vl for bad in FORBIDDEN_VIDEO_TAG_KEYS):
                failures.append(f"[VIDEO METADATA TAG: {scope}.{k}={v}] {rel}")
            scan_text_for_leaks(f"{k}={v}", rel, all_substrings, failures)


def main():
    ap = argparse.ArgumentParser(description="Audit public repository for leaks and forbidden files")
    ap.add_argument(
        "--blocklist",
        type=Path,
        default=Path(os.environ["AUDIT_BLOCKLIST_FILE"]) if os.environ.get("AUDIT_BLOCKLIST_FILE") else None,
        help="Optional local blocklist file (one forbidden token per line; never commit)",
    )
    ap.add_argument(
        "--allow-no-ffprobe",
        action="store_true",
        help="Do not fail if ffprobe is unavailable (degraded check)",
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

        if rel.startswith("docs/videos/") and ext in {".jpg", ".mp4"}:
            if ext == ".mp4":
                check_public_video(path, rel, all_substrings, args.allow_no_ffprobe, failures)
            else:
                check_public_poster(path, rel, all_substrings, failures)
            continue

        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            failures.append(f"[UNEXPECTED BINARY] {rel}")
            continue

        scan_text_for_leaks(text, rel, all_substrings, failures)

    if failures:
        sys.stderr.write("AUDIT FAILED:\n")
        for f in failures:
            sys.stderr.write(f"  - {f}\n")
        sys.exit(1)

    print("AUDIT PASSED: 0 leaks, 0 forbidden files, 0 vendor secrets")


if __name__ == "__main__":
    main()
