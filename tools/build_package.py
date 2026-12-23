#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
"""Build PKWARE ZipCrypto-encrypted JLY_Dash.zip and JLY_Dash-rollback.zip
compatible with JLY Allwinner T507 cluster USB updates.

Requires the cluster's own stock /etc/common/SerialNumber.qml and /etc/model
(pulled from your unit via ADB) plus the update password via JLY_ZIP_PASSWORD
or --password. No vendor secrets or proprietary files are stored in this repo.
"""
import argparse
import hashlib
import os
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import time
import zipfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Precompute standard IEEE 802.3 CRC-32 table (polynomial 0xEDB88320)
_CRC_TABLE = []
for _i in range(256):
    _c = _i
    for _ in range(8):
        _c = (0xEDB88320 ^ (_c >> 1)) if (_c & 1) else (_c >> 1)
    _CRC_TABLE.append(_c)


def _require(cond: bool, msg: str):
    if not cond:
        raise RuntimeError(msg)


def _zipcrypto_encrypt(data: bytes, crc32_val: int, password: bytes) -> bytes:
    k0, k1, k2 = 0x12345678, 0x23456789, 0x34567890
    tbl = _CRC_TABLE

    def upd(b: int):
        nonlocal k0, k1, k2
        k0 = (k0 >> 8) ^ tbl[(k0 ^ b) & 0xFF]
        k1 = ((k1 + (k0 & 0xFF)) * 134775813 + 1) & 0xFFFFFFFF
        k2 = (k2 >> 8) ^ tbl[(k2 ^ ((k1 >> 24) & 0xFF)) & 0xFF]

    for b in password:
        upd(b)

    header = os.urandom(11) + bytes([(crc32_val >> 24) & 0xFF])
    out = bytearray(12 + len(data))

    idx = 0
    for chunk in (header, data):
        for p in chunk:
            t = (k2 | 2) & 0xFFFF
            kb = ((t * (t ^ 1)) >> 8) & 0xFF
            out[idx] = p ^ kb
            upd(p)
            idx += 1
    return bytes(out)


def _dos_datetime(ts: float):
    lt = time.localtime(ts)
    dos_time = ((lt.tm_hour & 0x1F) << 11) | ((lt.tm_min & 0x3F) << 5) | ((lt.tm_sec // 2) & 0x1F)
    dos_date = (((max(1980, lt.tm_year) - 1980) & 0x7F) << 9) | ((lt.tm_mon & 0x0F) << 5) | (lt.tm_mday & 0x1F)
    return dos_time, dos_date


def build_encrypted_zip(src_root: Path, out_zip: Path, password: bytes):
    out_zip.parent.mkdir(parents=True, exist_ok=True)
    entries = []
    all_paths = sorted(src_root.rglob("*"), key=lambda p: (str(p.relative_to(src_root)), not p.is_dir()))
    local_chunks = []
    central_chunks = []
    offset = 0

    for p in all_paths:
        rel = p.relative_to(src_root).as_posix()
        st = p.stat()
        dos_time, dos_date = _dos_datetime(st.st_mtime)

        if p.is_dir():
            arcname = (rel.rstrip("/") + "/").encode("utf-8")
            flags = 0x0000
            comp_method = 0
            crc = 0
            comp_data = b""
            uncomp_len = 0
            ext_attr = ((0o040755 & 0xFFFF) << 16) | 0x10
        else:
            arcname = rel.encode("utf-8")
            plain = p.read_bytes()
            crc = zlib.crc32(plain) & 0xFFFFFFFF
            uncomp_len = len(plain)
            co = zlib.compressobj(level=9, method=zlib.DEFLATED, wbits=-15)
            deflated = co.compress(plain) + co.flush()
            if len(deflated) < len(plain):
                comp_method = 8
                payload = deflated
            else:
                comp_method = 0
                payload = plain
            comp_data = _zipcrypto_encrypt(payload, crc, password)
            flags = 0x0001
            mode = 0o100755 if (st.st_mode & stat.S_IXUSR or p.suffix == ".sh") else 0o100644
            ext_attr = (mode & 0xFFFF) << 16

        lfh = struct.pack(
            "<IHHHHHIIIHH",
            0x04034B50, 20, flags, comp_method, dos_time, dos_date,
            crc, len(comp_data), uncomp_len, len(arcname), 0,
        ) + arcname
        local_chunks.append(lfh)
        local_chunks.append(comp_data)

        cdh = struct.pack(
            "<IHHHHHHIIIHHHHHII",
            0x02014B50, (3 << 8) | 20, 20, flags, comp_method, dos_time, dos_date,
            crc, len(comp_data), uncomp_len, len(arcname), 0, 0, 0, 0, ext_attr, offset,
        ) + arcname
        central_chunks.append(cdh)
        offset += len(lfh) + len(comp_data)
        entries.append((arcname.decode(), uncomp_len, len(comp_data)))

    cd_bytes = b"".join(central_chunks)
    eocd = struct.pack(
        "<IHHHHIIH",
        0x06054B50, 0, 0, len(entries), len(entries), len(cd_bytes), offset, 0,
    )
    out_zip.write_bytes(b"".join(local_chunks) + cd_bytes + eocd)
    return entries


def verify_zip_and_simulate_update(src_root: Path, zip_path: Path, password: str, is_rollback: bool = False):
    print(f"\n=== Verifying {zip_path.name} ({zip_path.stat().st_size} bytes) ===")
    pw_bytes = password.encode("utf-8")

    # Verify CRC and decrypt every entry in-process (never exposes password on CLI argv)
    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.setpassword(pw_bytes)
        bad_entry = zf.testzip()
        _require(bad_entry is None, f"CRC/decryption check failed for entry: {bad_entry}")

        with tempfile.TemporaryDirectory(prefix="jly_verify_") as td:
            zf.extractall(td, pwd=pw_bytes)
            root_extracted = Path(td) / "JLY_Dash"
            _require(root_extracted.is_dir(), "Missing top-level JLY_Dash/ folder!")

            model_file = root_extracted / "etc" / "model"
            _require(model_file.is_file(), "Missing JLY_Dash/etc/model!")
            model_txt = model_file.read_text(encoding="utf-8")
            region_lines = [line for line in model_txt.splitlines() if "REGION" in line]
            _require(any(line.strip() == "REGION=0" for line in region_lines), f"Bad REGION in etc/model: {region_lines}")

            src_files = sorted(p for p in src_root.rglob("*") if p.is_file())
            ext_files = sorted(p for p in Path(td).rglob("*") if p.is_file())
            _require(len(src_files) == len(ext_files), f"File count mismatch: {len(src_files)} vs {len(ext_files)}")
            for sf in src_files:
                rel = sf.relative_to(src_root)
                ef = Path(td) / rel
                _require(ef.is_file(), f"Missing extracted file: {rel}")
                _require(
                    hashlib.sha256(sf.read_bytes()).hexdigest() == hashlib.sha256(ef.read_bytes()).hexdigest(),
                    f"SHA-256 mismatch for {rel}!",
                )

            if is_rollback:
                del_txt = (root_extracted / "delete.txt").read_text(encoding="utf-8").strip().splitlines()
                _require("/etc/logging" in del_txt and "/etc/images/style/bmw/logging.png" in del_txt, "Invalid rollback delete.txt!")
            else:
                for forbidden in ("usr/bin", "usr/lib", "etc/mdev", "etc/init.d", "fex", "bootlogo"):
                    _require(not (root_extracted / forbidden).exists(), f"FORBIDDEN path present: {forbidden}")
                del_lines = (root_extracted / "delete.txt").read_text(encoding="utf-8").strip().splitlines()
                _require("/etc/logging/bmw_obd_daemon" in del_lines, "Missing /etc/logging/bmw_obd_daemon in delete.txt!")
                for info in zf.infolist():
                    if info.filename in ("JLY_Dash/etc/logging/bmw_obd_daemon", "JLY_Dash/etc/logging/shift_play"):
                        unix_mode = (info.external_attr >> 16) & 0xFFFF
                        _require(bool(unix_mode & stat.S_IXUSR), f"{info.filename} missing executable bit in ZIP!")
                for rel_elf in ("etc/logging/bmw_obd_daemon", "etc/logging/shift_play"):
                    elf_p = root_extracted / rel_elf
                    _require(elf_p.is_file(), f"{rel_elf} missing!")
                    hdr = elf_p.read_bytes()[:20]
                    _require(
                        len(hdr) >= 20 and hdr[:4] == b"\x7fELF" and hdr[4] == 2 and struct.unpack("<H", hdr[18:20])[0] == 183,
                        f"{rel_elf} is not an aarch64 ELF binary!",
                    )
            print(f"OK: {len(src_files)} files SHA-256 verified!")


def stage_packages(
    staging_dir: Path,
    stock_serial: Path,
    stock_model: Path,
    daemon_bin: Path,
    shift_play_bin: Path,
    wheel: bool = False,
    voice: bool = False,
):
    payload_root = staging_dir / "payload"
    p_dash = payload_root / "JLY_Dash"
    p_log = p_dash / "etc" / "logging"
    p_common = p_dash / "etc" / "common"
    p_img = p_dash / "etc" / "images" / "style" / "bmw"
    p_log.mkdir(parents=True)
    p_common.mkdir(parents=True)
    p_img.mkdir(parents=True)

    shutil.copytree(ROOT / "cluster-ui" / "etc" / "logging", p_log, dirs_exist_ok=True)
    shutil.copy2(ROOT / "cluster-ui" / "assets" / "logging.png", p_img / "logging.png")
    shutil.copy2(ROOT / "cluster-ui" / "assets" / "shift_beep.wav", p_log / "shift_beep.wav")
    shutil.copy2(daemon_bin, p_log / "bmw_obd_daemon")
    shutil.copy2(shift_play_bin, p_log / "shift_play")
    os.chmod(p_log / "bmw_obd_daemon", 0o755)
    os.chmod(p_log / "shift_play", 0o755)
    if wheel or voice:
        (p_log / "wheel.on").write_text("1\n", encoding="utf-8")
    if voice:
        (p_log / "wheel_voice.on").write_text("1\n", encoding="utf-8")

    shutil.copy2(stock_model, p_dash / "etc" / "model")
    os.chmod(p_dash / "etc" / "model", 0o755)

    serial_patched = p_common / "SerialNumber.qml"
    shutil.copy2(stock_serial, serial_patched)
    subprocess.run(
        ["bash", str(ROOT / "tools" / "patch_serial_number.sh"), "apply", str(serial_patched)],
        check=True,
    )
    bak_file = p_common / "SerialNumber.qml.bak-stock"
    if bak_file.exists():
        bak_file.unlink()

    (p_dash / "delete.txt").write_text("/etc/logging/bmw_obd_daemon\n/etc/logging/shift_play\n/etc/logging/wheel.on\n/etc/logging/wheel_voice.on\n", encoding="utf-8")

    rollback_root = staging_dir / "rollback"
    r_dash = rollback_root / "JLY_Dash"
    (r_dash / "etc" / "common").mkdir(parents=True)
    shutil.copy2(stock_model, r_dash / "etc" / "model")
    os.chmod(r_dash / "etc" / "model", 0o755)
    shutil.copy2(stock_serial, r_dash / "etc" / "common" / "SerialNumber.qml")
    (r_dash / "delete.txt").write_text("/etc/logging\n/etc/images/style/bmw/logging.png\n", encoding="utf-8")

    return payload_root, rollback_root


def main():
    ap = argparse.ArgumentParser(description="Build encrypted JLY USB update & rollback ZIPs")
    ap.add_argument("--stock-serial-qml", required=True, type=Path, help="Stock /etc/common/SerialNumber.qml from your cluster")
    ap.add_argument("--stock-model", required=True, type=Path, help="Stock /etc/model from your cluster")
    ap.add_argument("--daemon-bin", default=ROOT / "obd-daemon" / "bmw_obd_daemon_aarch64", type=Path)
    ap.add_argument("--shift-play-bin", default=ROOT / "obd-daemon" / "shift_play_aarch64", type=Path)
    ap.add_argument("--out-dir", default=ROOT / "dist", type=Path)
    ap.add_argument("--password", default=os.environ.get("JLY_ZIP_PASSWORD", ""), help="USB update ZIP password (or set JLY_ZIP_PASSWORD)")
    ap.add_argument("--wheel", action="store_true", help="Read the right thumbwheel (experimental, off by default)")
    ap.add_argument("--wheel-voice", action="store_true", help="As --wheel, plus the voice button")
    args = ap.parse_args()

    if not args.password:
        sys.stderr.write("ERROR: Provide ZIP password via --password or JLY_ZIP_PASSWORD environment variable.\n")
        sys.exit(1)

    for req in (args.stock_serial_qml, args.stock_model, args.daemon_bin, args.shift_play_bin):
        if not req.is_file():
            sys.stderr.write(f"ERROR: Required file missing: {req}\n")
            sys.exit(1)

    pw_bytes = args.password.encode("utf-8")

    with tempfile.TemporaryDirectory(prefix="jly_stage_") as td:
        td_path = Path(td)
        payload_root, rollback_root = stage_packages(
            td_path, args.stock_serial_qml, args.stock_model, args.daemon_bin, args.shift_play_bin, args.wheel, args.wheel_voice
        )
        tmp_payload_zip = td_path / "JLY_Dash.zip"
        tmp_rollback_zip = td_path / "JLY_Dash-rollback.zip"

        build_encrypted_zip(payload_root, tmp_payload_zip, pw_bytes)
        verify_zip_and_simulate_update(payload_root, tmp_payload_zip, args.password, is_rollback=False)

        build_encrypted_zip(rollback_root, tmp_rollback_zip, pw_bytes)
        verify_zip_and_simulate_update(rollback_root, tmp_rollback_zip, args.password, is_rollback=True)

        args.out_dir.mkdir(parents=True, exist_ok=True)
        payload_zip = args.out_dir / "JLY_Dash.zip"
        rollback_zip = args.out_dir / "JLY_Dash-rollback.zip"
        shutil.move(str(tmp_payload_zip), str(payload_zip))
        shutil.move(str(tmp_rollback_zip), str(rollback_zip))

    print("\nSHA-256 checksums:")
    for z in (payload_zip, rollback_zip):
        print(f"  {hashlib.sha256(z.read_bytes()).hexdigest()}  {z}")


if __name__ == "__main__":
    main()
