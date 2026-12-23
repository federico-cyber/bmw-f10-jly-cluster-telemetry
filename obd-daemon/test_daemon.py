#!/usr/bin/env python3
"""End-to-end integration test for bmw_obd_daemon using a realistic mock THOR CanAdapterElm TCP server.

Tests:
  1. CAN_ENABLED=0 auto-wake via RAM-only ISOTP 00 03 (zero RESET FF FF, zero EEPROM writes)
  2. DME 0x12 + EGS 0x18 VIN handshake (0xF1)
  3. UDS 0x2C 0x01 F3 00 (2 chunks = 38 DIDs) + 22 F3 00 live decoding against real F10 bytes
  4. 6-cylinder timing retard computation + 4s peak hold under WOT load (C5 pulling -5.8 deg)
  5. Real gauge oil pressure (abs - ambient), overboost, throttle cut, EGS 8HP oil temp & clutch A-E
  6. HTTP /live.json with MCU query push + /reset + unified CSV file writing
  7. Clean SIGTERM shutdown sending 2C 03 F3 00 and flushing CSV
"""
import json
import os
import signal
import socket
import struct
import subprocess
import tempfile
import threading
import time
import urllib.request
from pathlib import Path

# Live values modeled on a BMW F10 535i N55 (WOT pull with C5 -5.8 deg retard + 4 misfires)
LIVE_DIDS = {
    0x4807: struct.pack(">H", int(3750 / 0.25)),          # RPM = 3750
    0x4201: struct.pack(">H", int(1012.0 / 0.0390625)),   # Ambient = 1012 hPa
    0x4205: struct.pack(">H", int(2652.0 / 0.078125)),    # Boost pre-TB = +1.64 bar gauge
    0x4A2D: struct.pack(">H", int(2500.0 / 0.078125)),    # MAP
    0x4AB0: struct.pack(">H", int(2252.0 / 0.0390625)),   # Boost Target = +1.24 bar gauge
    0x4AAB: struct.pack(">H", int(78.0 / 0.00152588)),    # WGDC 78%
    0x4600: struct.pack(">h", int(38.0 / 0.02441406)),    # Throttle Act = 38% (CUT!)
    0x4601: struct.pack(">H", int(38.0 / 0.00152588)),    # Throttle Req = 38%
    0x480B: struct.pack(">H", int(99.5 / 0.0015259)),     # Pedal = 99.5%
    0x4300: struct.pack(">B", int((95.0 + 48.0) / 0.75)), # Coolant = 95 C
    0x4402: struct.pack(">H", int((108.0 + 48.0) / 0.75)),# Oil Temp = 108 C
    0x586F: struct.pack(">h", 4612),                      # Oil Press Abs = 4.612 bar -> 3.60 gauge
    0x5862: struct.pack(">H", 4512),                      # Oil Press Target Abs = 4.512 -> 3.50 gauge
    0x580F: struct.pack(">B", int((54.0 + 48.0) / 0.75)), # IAT = 54 C
    0x58EF: struct.pack(">H", int(185.0 / 0.005)),        # HPFP = 185 bar
    0x4AC4: struct.pack(">H", int(185.0 / 0.005)),        # HPFP Target = 185 bar
    0x58F3: struct.pack(">H", 5990),                      # LPFP = 5.99 bar
    0x4A50: struct.pack(">H", int(0.823 / 0.00024414)),   # Lambda = 0.823 -> AFR 12.1
    0x4704: struct.pack(">H", int(0.820 / 0.00024414)),   # Lambda Target = 0.820
    0x5806: struct.pack(">H", 32768),                     # STFT = 1.000
    0x4A85: struct.pack(">H", 35787),                     # LTFT = 1.092
    0x5891: struct.pack(">h", 1040),                      # Torque = 520 Nm
    0x5813: struct.pack(">B", int(144.0 / 0.75)),         # Rel Load = 144%
    0x5853: struct.pack(">H", 14150),                     # Battery IBS = 14.15 V
    0x4A36: struct.pack(">B", 1),                         # Knock Flag = 1
    # Timing in firing order 1-5-3-6-2-4 (base = 10.0 deg, C5 = 4.2 -> -5.8 deg retard!)
    0x4A49: struct.pack(">h", 100),  # C1: 10.0
    0x4A4A: struct.pack(">h", 42),   # C5: 4.2 (-5.8!)
    0x4A4C: struct.pack(">h", 100),  # C3: 10.0
    0x4A4D: struct.pack(">h", 70),   # C6: 7.0 (-3.0)
    0x4A4E: struct.pack(">h", 85),   # C2: 8.5 (-1.5)
    0x4A4F: struct.pack(">h", 70),   # C4: 7.0 (-3.0)
    0x4B23: struct.pack(">H", 0),    # Misf C1
    0x4B24: struct.pack(">H", 0),    # Misf C2
    0x4B25: struct.pack(">H", 0),    # Misf C3
    0x4B30: struct.pack(">H", 1),    # Misf C4
    0x4B31: struct.pack(">H", 4),    # Misf C5
    0x4B32: struct.pack(">H", 0),    # Misf C6
    0x58DB: struct.pack(">H", 5),    # Misf Total
    0x5852: struct.pack(">H", 9500),
    0x5854: struct.pack(">B", 96),
    0x4306: struct.pack(">B", 72),
    0x58ED: struct.pack(">B", 23),
    # Slow DIDs
    0x4A30: struct.pack(">h", 10),
    0x4A31: struct.pack(">h", -20),
    0x4A32: struct.pack(">h", 15),
    0x4A33: struct.pack(">h", 30),
    0x4A34: struct.pack(">h", 250),
    0x4A35: struct.pack(">h", -10),
    0x58B1: struct.pack(">H", 1200),
    0x58B5: struct.pack(">H", 1210),
    0x58B3: struct.pack(">H", 1180),
    0x58B6: struct.pack(">H", 1190),
    0x58B2: struct.pack(">H", 1420),
    0x58B4: struct.pack(">H", 1310),
    0x4A37: struct.pack(">H", 420),
    0x4A38: struct.pack(">H", 450),
    0x4A39: struct.pack(">H", 390),
    0x4A3A: struct.pack(">H", 580),
    0x4A3B: struct.pack(">H", 310),
    0x4A3C: struct.pack(">H", 530),
    0x4AAA: struct.pack(">H", 34811),
    0x58EA: struct.pack(">B", 70),
    0x58EC: struct.pack(">B", 137),
    0x4ABC: struct.pack(">H", 820),
    # Battery IBS SoC & SoH (AEP_INFO_2 0x4023 + 0x5916)
    0x5916: struct.pack(">B", 158),                       # Relative SoC = 79%
    0x4023: bytes([
        90,        # [0] cap_ah = 90 Ah
        88 + 128,  # [1] SOH = 88% (raw - 128)
        78,        # [2] SOC_FIT = 78%
    ] + [0] * 8 + [
        42,        # [11] start_lim = 42%
    ] + [0] * 5 + [
        79,        # [17] SOC_AKTUELL = 79%
    ] + [0] * 10),
    # EGS 0x18
    0xDA12: struct.pack(">H", 96 + 48),   # 8HP Oil Temp = 96 C
    0xDA22: struct.pack(">H", 2),         # TCC closed
    0xDA2E: struct.pack(">H", 5),         # Gear 5
    0xDA2A: struct.pack(">HH", 3750, 3100),
    0x413A: struct.pack(">5h", -142, -132, 436, -65, 387),
    0x4140: struct.pack(">5h", 58, 12, 49, 6, 33),
}


def ck(b):
    return sum(b) & 0xFF


def make_bmwfast(tgt, src, pld):
    n = len(pld)
    if n <= 63:
        h = bytes([0x80 | n, tgt, src])
    else:
        h = bytes([0x80, tgt, src, n])
    f = h + pld
    return f + bytes([ck(f)])


class MockThorServer:
    def __init__(self):
        self.srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.srv.bind(("127.0.0.1", 0))
        self.port = self.srv.getsockname()[1]
        self.srv.listen(4)
        self.stop_ev = threading.Event()
        self.saw_wake_isotp = False
        self.saw_reset_ffff = False
        self.saw_clear_dtc = False
        self.saw_read_dtc = False
        self.dtc_read_count = 0
        self.inject_stale_59_once = False
        self.saw_clear_f300_on_exit = False
        # Realistic F10 N55 DME DTCs: confirmed 135704 (0x28) + active/confirmed/pending 118402 (0x2F)
        # Put confirmed first to verify daemon sorts active DTCs first!
        self.dme_dtcs = [(0x135704, 0x28), (0x118402, 0x2F)]
        self.f300_list = []
        self.block_reads = 0
        self.wheel_reads = 0
        self.can_enabled = 0  # Start in CAN_ENABLED=0 to test auto-wake!
        self.dids = dict(LIVE_DIDS)
        self.dids_lock = threading.Lock()
        self.thr = threading.Thread(target=self._run, daemon=True)
        self.thr.start()

    def set_did(self, did, raw_bytes):
        with self.dids_lock:
            self.dids[did] = raw_bytes

    def _recv_exact(self, conn, n):
        buf = b""
        while len(buf) < n:
            c = conn.recv(n - len(buf))
            if not c:
                return None
            buf += c
        return buf

    def _run(self):
        self.srv.settimeout(0.2)
        while not self.stop_ev.is_set():
            try:
                conn, _ = self.srv.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            self._handle(conn)

    def _handle(self, conn):
        conn.settimeout(0.5)
        try:
            while not self.stop_ev.is_set():
                try:
                    b0 = self._recv_exact(conn, 1)
                except socket.timeout:
                    continue
                if not b0:
                    break
                if b0[0] == 0x00:
                    # CAN telegram 2 (00 03 ...)
                    rest_hdr = self._recv_exact(conn, 12)
                    if not rest_hdr:
                        break
                    dlen = (rest_hdr[10] << 8) | rest_hdr[11]
                    tail = self._recv_exact(conn, dlen + 1)
                    if not tail:
                        break
                    self.saw_wake_isotp = True
                    self.can_enabled = 1
                    st = bytes([0x02, 0x00, 0x01, 0x00, 0x03])
                    conn.sendall(st)
                    continue
                h2 = self._recv_exact(conn, 2)
                if not h2:
                    break
                fmt, tgt, src = b0[0], h2[0], h2[1]
                dlen = fmt & 0x3F
                ext = b""
                if dlen == 0:
                    b3 = self._recv_exact(conn, 1)
                    ext += b3
                    dlen = b3[0]
                tail = self._recv_exact(conn, dlen + 1)
                if not tail:
                    break
                pld = tail[:-1]
                raw_tx = b0 + h2 + ext + tail
                # Echo TX like CanAdapterElm
                conn.sendall(raw_tx)

                # Adapter internal commands
                if tgt == 0xF1 and src == 0xF1:
                    if pld == b"\xFF\xFF":
                        self.saw_reset_ffff = True
                    elif pld == b"\xFD\xFD":
                        conn.sendall(make_bmwfast(0xF1, 0xF1, bytes([0xFD, 0x00, 0x10, 0x01, 0x0F])))
                    elif pld == b"\xFC\xFC":
                        conn.sendall(make_bmwfast(0xF1, 0xF1, bytes([0xFC, 146])))
                    elif pld == b"\xFA\xFA":
                        st = (0x03 if self.can_enabled else 0x00)
                        conn.sendall(make_bmwfast(0xF1, 0xF1, bytes([0xFA, st, 0x05])))
                    continue

                if not self.can_enabled:
                    continue

                # ECU UDS handling
                sid = pld[0]
                if sid == 0x14:
                    self.saw_clear_dtc = True
                    continue
                if sid == 0x19 and tgt == 0x12 and len(pld) >= 3 and pld[1] == 0x02:
                    self.saw_read_dtc = True
                    self.dtc_read_count += 1
                    out = bytearray([0x59, 0x02, 0xFF])
                    for code, st in self.dme_dtcs:
                        out.extend([(code >> 16) & 0xFF, (code >> 8) & 0xFF, code & 0xFF, st])
                    conn.sendall(make_bmwfast(src, tgt, bytes(out)))
                    continue
                if sid == 0x22 and len(pld) == 3:
                    did = (pld[1] << 8) | pld[2]
                    if did == 0xF190:
                        conn.sendall(make_bmwfast(src, tgt, b"\x62\xF1\x90" + b"WBAXX00000TEST001"))
                    elif did == 0xF300 and tgt == 0x12:
                        if not self.f300_list:
                            conn.sendall(make_bmwfast(src, tgt, b"\x7F\x22\x31"))
                        else:
                            if self.inject_stale_59_once:
                                self.inject_stale_59_once = False
                                conn.sendall(make_bmwfast(src, tgt, b"\x59\x02\xFF\x11\x84\x02\x2F"))
                            out = bytearray(b"\x62\xF3\x00")
                            with self.dids_lock:
                                for d, ln in self.f300_list:
                                    out.extend(self.dids[d][:ln])
                            self.block_reads += 1
                            conn.sendall(make_bmwfast(src, tgt, bytes(out)))
                    else:
                        if did == 0xD081:
                            assert tgt == 0x02
                            self.wheel_reads += 1
                        with self.dids_lock:
                            val = self.dids.get(did)
                        if val is not None:
                            conn.sendall(make_bmwfast(src, tgt, bytes([0x62, pld[1], pld[2]]) + val))
                        else:
                            conn.sendall(make_bmwfast(src, tgt, b"\x7F\x22\x31"))
                elif sid == 0x2C and tgt == 0x12 and len(pld) >= 4:
                    sub = pld[1]
                    ddid = (pld[2] << 8) | pld[3]
                    if ddid != 0xF300:
                        conn.sendall(make_bmwfast(src, tgt, b"\x7F\x2C\x31"))
                    elif sub == 0x03:
                        if self.block_reads > 0:
                            self.saw_clear_f300_on_exit = True
                        self.f300_list = []
                        conn.sendall(make_bmwfast(src, tgt, b"\x6C\x03\xF3\x00"))
                    elif sub == 0x01:
                        pos = 4
                        while pos + 4 <= len(pld):
                            d = (pld[pos] << 8) | pld[pos + 1]
                            ln = pld[pos + 3]
                            self.f300_list.append((d, ln))
                            pos += 4
                        conn.sendall(make_bmwfast(src, tgt, b"\x6C\x01\xF3\x00"))
        finally:
            conn.close()

    def close(self):
        self.stop_ev.set()
        self.srv.close()


def main():
    here = Path(__file__).resolve().parent
    bin_path = here / "bmw_obd_daemon_x86"
    if not bin_path.is_file():
        src_path = here / "bmw_obd_daemon.c"
        subprocess.run(
            ["gcc", "-O2", "-Wall", "-Wextra", "-pthread", str(src_path), "-lm", "-o", str(bin_path)],
            check=True,
        )
    assert bin_path.is_file(), f"Missing {bin_path}"

    with tempfile.TemporaryDirectory(prefix="bmw_csv_test_") as td:
        probe = Path(td) / "test_csv_recovery"
        subprocess.run(["gcc", "-O2", "-Wall", "-Wextra", "-pthread",
                        str(here / "test_csv_recovery.c"), "-lm", "-o", str(probe)], check=True)
        subprocess.run([str(probe)], cwd=td, check=True)

    mock = MockThorServer()
    mock.inject_stale_59_once = True
    # Pick a free local HTTP port
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    http_port = s.getsockname()[1]
    s.close()

    with tempfile.TemporaryDirectory(prefix="bmw_obd_test_") as td:
        proc = subprocess.Popen(
            [str(bin_path), "--host", "127.0.0.1", "--port", str(mock.port),
             "--http-port", str(http_port), "--usb-dir", td, "-v",
             "--map-state", str(Path(td) / "mhd_map.state")],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True
        )
        try:
            data = None
            for _ in range(40):
                time.sleep(0.1)
                try:
                    url = f"http://127.0.0.1:{http_port}/live.json?spd=162&tach=2000&gear=M5&mode=SPORT%2B&fuel=56&odo=150000&out=14.5&rtc=20261128_184512"
                    with urllib.request.urlopen(url, timeout=1.0) as r:
                        data = json.loads(r.read().decode())
                        if data.get("dme_ok") and data.get("egs_ok") and data.get("csv_rows", 0) >= 3 and data.get("egs_gear") == 5:
                            break
                except Exception:
                    pass

            assert data is not None, "Daemon HTTP did not respond!"
            print("LIVE JSON:", json.dumps(data, indent=2))

            assert mock.saw_wake_isotp, "Did not auto-wake CAN_ENABLED=0 via ISOTP!"
            assert not mock.saw_reset_ffff, "FORBIDDEN: sent FF FF reset!"
            assert not mock.saw_clear_dtc, "FORBIDDEN: sent 0x14 Clear-DTC!"
            assert data["thor_ok"] == 1 and data["dme_ok"] == 1 and data["egs_ok"] == 1
            assert data["block_dids"] == 38, f"Expected 38 packed DIDs, got {data['block_dids']}"
            assert data["vin"] == "WBAXX00000TEST001"
            assert abs(data["rpm"] - 3750.0) < 2.0
            assert abs(data["boost"] - 1.64) < 0.02
            assert abs(data["boost_tgt"] - 1.24) < 0.02
            assert abs(data["thr"] - 38.0) < 0.5
            assert abs(data["ped"] - 99.5) < 0.5
            assert abs(data["oil_p"] - 3.60) < 0.05
            assert abs(data["oil_p_tgt"] - 3.50) < 0.05
            assert abs(data["atf_t"] - 96.0) < 0.5
            assert data["cl_p"] == [-142, -132, 436, -65, 387]
            assert data["cl_t"] == [58, 12, 49, 6, 33]
            assert data["misf"] == [0, 0, 0, 1, 4, 0]
            assert abs(data["corr"][4] - (-5.8)) < 0.2, f"Expected C5 -5.8 deg, got {data['corr']}"
            assert data["usb_ok"] == 1 and data["csv_ok"] == 1 and data["csv_rows"] >= 3
            assert mock.saw_read_dtc, "Did not poll DME DTCs via UDS 0x19 0x02!"
            assert mock.dtc_read_count == 1, f"Expected only initial DTC read during WOT, got {mock.dtc_read_count}"
            assert not mock.inject_stale_59_once, "Stale 0x59 frame was not injected/consumed!"
            assert data["dtc_ok"] == 1 and data["dtc_cnt"] == 2 and data["dtc_act"] == 1, f"Bad DTC JSON: {data}"
            assert data["dtc_codes"] == "118402 135704", f"Expected active DTC first, got {data['dtc_codes']}"
            assert data["batt_soc_ok"] == 1 and data["batt_soc"] == 79, f"Bad batt_soc: {data}"
            assert data["batt_soh_ok"] == 1 and data["batt_soh"] == 88, f"Bad batt_soh: {data}"
            assert data["batt_cap_ah"] == 90, f"Bad batt_cap_ah: {data}"

            # Drop timing retard immediately (all cylinders 10.0 deg) -> CSV must log corr_inst=0.0
            # while /live.json keeps 4s peak hold (-5.8 deg) for cluster readability!
            for tim_did in (0x4A4A, 0x4A4D, 0x4A4E, 0x4A4F):
                mock.set_did(tim_did, struct.pack(">h", 100))
            time.sleep(0.35)
            with urllib.request.urlopen(url, timeout=1.0) as r:
                hold_data = json.loads(r.read().decode())
            assert abs(hold_data["corr"][4] - (-5.8)) < 0.2, (
                f"Expected /live.json 4s peak hold -5.8 deg, got {hold_data['corr']}"
            )

            assert data["egs_gear"] == 5
            mock.set_did(0xDA2E, None)
            for _ in range(40):
                time.sleep(0.1)
                with urllib.request.urlopen(url, timeout=1.0) as response:
                    if json.load(response)["egs_gear"] == -1:
                        break
            else:
                raise AssertionError("Rejected gear was still reported")
            # The first current read (tick 9) preceded gear (tick 11).
            # Reject the next one and wait for one complete 80-tick rotation.
            mock.set_did(0x5852, None)
            start = mock.block_reads
            deadline = time.monotonic() + 15
            while mock.block_reads < start + 83 and time.monotonic() < deadline:
                time.sleep(0.05)
            assert mock.block_reads >= start + 83, (start, mock.block_reads)
            # MHD map slot: the needle is held on slot x 1000 rpm while the DME reports 3750 rpm.
            map_state = Path(td) / "mhd_map.state"

            def hold_tach(tach, seconds):
                last = None
                end = time.time() + seconds
                while time.time() < end:
                    with urllib.request.urlopen(f"http://127.0.0.1:{http_port}/live.json?tach={tach}", timeout=1.0) as r:
                        last = json.loads(r.read().decode())
                    time.sleep(0.07)
                assert last["dme_ok"] == 1
                return last["mhd_map"]

            assert hold_tach(2000, 1.2) == 2
            assert map_state.read_text().strip() == "2"
            assert hold_tach(3020, 1.2) == 3, "needle within tolerance of 3000 must read slot 3"
            assert hold_tach(1000, 0.3) == 3, "a value held too briefly must not change the slot"
            assert hold_tach(3750, 0.4) == 3, "tach equal to the real engine speed is not the menu"
            assert hold_tach(3700, 2.0) == 3, "a needle off the thousands is not the menu"
            assert hold_tach(4000, 1.2) == 4
            assert hold_tach(0, 1.2) == 4, "0 rpm belongs to another menu page"
            assert hold_tach(1000, 1.2) == 4, "after another page the slot is no longer followed"
            assert hold_tach(3750, 2.0) == 4
            assert hold_tach(1000, 1.2) == 1, "a new menu session is followed again"
            assert map_state.read_text().strip() == "1"
            assert hold_tach(-1, 1.0) == 1, "a missing tach keeps the remembered slot"
            # Steady driving on a thousand: needle and engine speed agree, so it is not the menu.
            mock.set_did(0x4807, struct.pack(">H", int(3000 / 0.25)))
            assert hold_tach(3750, 1.0) == 1
            assert hold_tach(3000, 1.5) == 1, "needle equal to the engine speed must not read as slot 3"
            mock.set_did(0x4807, struct.pack(">H", int(2900 / 0.25)))
            assert hold_tach(3750, 1.0) == 1
            assert hold_tach(3000, 1.5) == 1, "a gap under 150 rpm is not the menu"
            # Two isolated samples on a thousand, far apart in time, are not a hold.
            mock.set_did(0x4807, struct.pack(">H", int(3750 / 0.25)))
            hold_tach(3750, 1.0)
            assert hold_tach(2000, 0.15) == 1
            time.sleep(1.0)
            assert hold_tach(2000, 0.15) == 1, "isolated samples must not add up to a hold"
            mock.set_did(0x4807, struct.pack(">H", int(3750 / 0.25)))
            hold_tach(3750, 1.0)
            with urllib.request.urlopen(f"http://127.0.0.1:{http_port}/live.json?tach=3750", timeout=1.0) as r:
                assert json.loads(r.read().decode())["mhd_map_seen"] == 1

            # Test /reset endpoint
            with urllib.request.urlopen(f"http://127.0.0.1:{http_port}/reset", timeout=1.0) as r:
                rj = json.loads(r.read().decode())
                assert rj["reset"] is True

            # Clean SIGTERM shutdown
            proc.send_signal(signal.SIGTERM)
            proc.wait(timeout=3.0)
            assert mock.saw_clear_f300_on_exit, "Did not clear 0xF300 on SIGTERM!"

            # Verify CSV file contents: WOT rows had -5.8, final rows after recovery have corr_inst = 0.0
            csvs = list((Path(td) / "bmw-logs").glob("f10_*.csv"))
            assert len(csvs) == 1, f"Expected 1 CSV, got {csvs}"
            lines = csvs[0].read_text().strip().splitlines()
            print(f"CSV OK: {csvs[0].name} ({len(lines)} lines)")
            assert len(lines) >= 6
            hdr = lines[0].split(",")
            assert len(hdr) == len(set(hdr)) and all(len(row.split(",")) == len(hdr) for row in lines)
            for name in ("rpm", "rough_c6", "maf", "egs_gear", "cluster_rpm", "batt_soc"):
                assert name + "_age_ms" in hdr
            assert any(int(row.split(",")[hdr.index("rpm_age_ms")]) >= 0 for row in lines[1:])
            rows = [dict(zip(hdr, line.split(","))) for line in lines[1:]]
            assert len(hdr) == 185 and hdr[175] == "cluster_rpm_age_ms"
            assert rows[0]["ibs_current_a"] == "" and rows[0]["ibs_current_age_ms"] == "-1"
            assert any(row["ibs_current_a"] == "-10.000" and int(row["ibs_current_age_ms"]) >= 0 for row in rows)
            assert rows[-1]["ibs_current_a"] == "" and rows[-1]["ibs_current_age_ms"] == "-1"
            assert rows[-1]["wpump_target_raw"] == "72.000"
            assert rows[-1]["wpump_current_a"] == "11.500"
            assert rows[-1]["ibs_temp_c"] == "24.000"
            assert rows[-1]["boost_delta_bar"] == "0.400"
            assert rows[0]["egs_gear"] == rows[0]["egs_gear_age_ms"] == "-1"
            assert any(row["egs_gear"] == "5" and int(row["egs_gear_age_ms"]) >= 0 for row in rows)
            assert rows[-1]["egs_gear"] == rows[-1]["egs_gear_age_ms"] == "-1"
            assert any(float(row["maf_kgh"]) == 82 and int(row["maf_age_ms"]) >= 0 for row in rows)
            assert any(float(row["rough_c1"]) == 0.063 and int(row["rough_c1_age_ms"]) >= 0 for row in rows)
            idx_corr5 = hdr.index("corr_c5")
            idx_clc = hdr.index("cl_c_mbar")
            idx_gear = hdr.index("gear")
            corr5_vals = [float(line.split(",")[idx_corr5]) for line in lines[1:]]
            assert any(abs(v - (-5.8)) < 0.2 for v in corr5_vals), f"Expected -5.8 in CSV corr_c5, got {corr5_vals}"
            assert abs(corr5_vals[-1] - 0.0) < 0.05, f"Expected CSV to log corr_inst=0.0 (not peak hold), got {corr5_vals[-1]}"
            assert lines[-1].split(",")[idx_clc] == "436" and lines[-1].split(",")[idx_gear] == "M5"
            idx_dtc_cnt = hdr.index("dme_dtc_cnt")
            idx_dtc = hdr.index("dme_dtc")
            idx_soc = hdr.index("batt_soc_pct")
            assert any(row.split(",")[hdr.index("cluster_rpm")] == "2000" for row in lines[1:])
            idx_soh = hdr.index("batt_soh_pct")
            assert lines[-1].split(",")[idx_dtc_cnt] == "2", f"Bad CSV dme_dtc_cnt: {lines[-1]}"
            assert lines[-1].split(",")[idx_dtc] == "118402;135704", f"Bad CSV dme_dtc: {lines[-1]}"
            assert lines[-1].split(",")[idx_soc] == "79", f"Bad CSV batt_soc_pct: {lines[-1]}"
            assert lines[-1].split(",")[idx_soh] == "88", f"Bad CSV batt_soh_pct: {lines[-1]}"
            dtc_log = Path(td) / "bmw-logs" / "dme_dtc.log"
            assert dtc_log.is_file(), "Missing bmw-logs/dme_dtc.log!"
            dtc_txt = dtc_log.read_text()
            print("DTC LOG:", dtc_txt.strip())
            assert "cnt=2 | active=1 | 118402(st=0x2F,ACT,CONF,PEND) 135704(st=0x28,CONF)" in dtc_txt

            print("ALL INTEGRATION + CORR_INST CSV + DME DTC + MHD MAP ASSERTIONS PASSED!")
        finally:
            if proc.poll() is None:
                proc.kill()
            mock.close()

        # The remembered slot survives a daemon restart; a damaged state file reads as unknown.
        # A slot restored from the file becomes "seen" when the needle confirms the same slot.
        map_state.write_text("2\n")
        mock2 = MockThorServer()
        sm = socket.socket()
        sm.bind(("127.0.0.1", 0))
        hpm = sm.getsockname()[1]
        sm.close()
        procm = subprocess.Popen(
            [str(bin_path), "--host", "127.0.0.1", "--port", str(mock2.port), "--http-port", str(hpm),
             "--usb-dir", td, "--map-state", str(map_state)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
        )
        try:
            seen = []
            deadline = time.time() + 8
            while time.time() < deadline:
                time.sleep(0.07)
                try:
                    with urllib.request.urlopen(f"http://127.0.0.1:{hpm}/live.json?tach=2000", timeout=1.0) as r:
                        j = json.loads(r.read().decode())
                except Exception:
                    continue
                assert j["mhd_map"] == 2
                seen.append(j["mhd_map_seen"])
                if j["mhd_map_seen"] == 1:
                    break
            assert seen and seen[0] == 0 and seen[-1] == 1, seen
        finally:
            procm.kill()
            procm.wait()
            mock2.close()

        for content, expected in (("1\n", 1), ("9\n", 0), ("x", 0)):
            map_state.write_text(content)
            sm = socket.socket()
            sm.bind(("127.0.0.1", 0))
            hpm = sm.getsockname()[1]
            sm.close()
            procm = subprocess.Popen(
                [str(bin_path), "--host", "127.0.0.1", "--port", "1", "--http-port", str(hpm),
                 "--usb-dir", td, "--map-state", str(map_state)],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
            )
            try:
                got = None
                for _ in range(40):
                    time.sleep(0.1)
                    try:
                        with urllib.request.urlopen(f"http://127.0.0.1:{hpm}/live.json", timeout=1.0) as r:
                            got = json.loads(r.read().decode())
                            assert got["mhd_map_seen"] == 0, "a restored slot is not a slot seen in this run"
                            got = got["mhd_map"]
                            break
                    except Exception:
                        pass
                assert got == expected, f"state {content!r}: mhd_map {got}, expected {expected}"
            finally:
                procm.kill()
                procm.wait()
        print("MHD MAP PERSISTENCE ASSERTIONS PASSED!")

    # Steering wheel buttons: clicks reach /wheel once, in order; nothing is read without --wheel, under load, or moving with the menu closed.
    for wheel in (True, False):
        with tempfile.TemporaryDirectory(prefix="bmw_obd_wheel_") as td:
            mockw = MockThorServer()
            idle = bytes(14)
            mockw.set_did(0xD081, idle)
            mockw.set_did(0x4807, struct.pack(">H", int(800 / 0.25)))
            mockw.set_did(0x480B, b"\x00\x00")
            sw = socket.socket()
            sw.bind(("127.0.0.1", 0))
            hpw = sw.getsockname()[1]
            sw.close()
            procw = subprocess.Popen(
                [str(bin_path), "--host", "127.0.0.1", "--port", str(mockw.port), "--http-port", str(hpw),
                 "--usb-dir", td, "--map-state", str(Path(td) / "m")] + (["--wheel-voice"] if wheel else []),
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
            )

            def ask(path):
                with urllib.request.urlopen(f"http://127.0.0.1:{hpw}{path}", timeout=2.0) as r:
                    return json.loads(r.read().decode())

            def turn(pos, value, hold=0.25):
                raw = bytearray(idle)
                raw[pos] = value
                mockw.set_did(0xD081, bytes(raw))
                time.sleep(hold)
                mockw.set_did(0xD081, idle)
                time.sleep(0.25)
                ask(f"/live.json?spd={speed}")  # the cluster keeps sending the road speed

            def full_rate():
                """10 engine blocks within 5 s: the menu rate gives 5 at most, a busy test host still passes."""
                blocks, end = mockw.block_reads, time.time() + 5
                while time.time() < end:
                    if mockw.block_reads - blocks >= 10:
                        return True
                    time.sleep(0.05)
                return False

            speed = 0
            try:
                deadline = time.time() + 15
                j = {}
                while time.time() < deadline:
                    time.sleep(0.1)
                    try:
                        if ask("/live.json?spd=0")["dme_ok"] and (not wheel or ask("/wheel?after=-1")["ok"]):
                            j = ask("/wheel?after=-1")
                            break
                    except OSError:
                        pass
                assert j == {"on": int(wheel), "ok": int(wheel), "seq": 0, "ev": ""}, j
                if not wheel:
                    turn(8, 3)
                    assert mockw.wheel_reads == 0 and ask("/wheel?after=0")["ev"] == ""
                    continue
                turn(8, 3)
                turn(8, 2)
                turn(8, 1)
                turn(6, 1)
                got = ask("/wheel?after=0")
                assert got["ev"] == "udev" and got["seq"] == 4, got
                assert ask("/wheel?after=4")["ev"] == ""
                # Moving with the menu closed: no button read, the engine data keep their full rate.
                speed = 40
                ask("/live.json?spd=40")
                time.sleep(0.3)
                reads = mockw.wheel_reads
                turn(8, 1)
                assert mockw.wheel_reads == reads
                assert ask("/wheel?after=4")["ev"] == ""
                # Menu open, moving too: the buttons take almost all the reads, the DME block about one per second.
                ask("/wheel?after=4&menu=1")
                time.sleep(0.2)
                blocks, reads = mockw.block_reads, mockw.wheel_reads
                for _ in range(20):
                    time.sleep(0.1)
                    ask("/wheel?after=4&menu=1")
                assert 1 <= mockw.block_reads - blocks <= 4, mockw.block_reads - blocks
                assert mockw.wheel_reads - reads > 20
                assert ask("/live.json")["dme_ok"] == 1
                # The cluster stops asking: normal telemetry again.
                ask("/wheel?after=4")
                assert full_rate(), "normal telemetry not back after the menu"
                # Parked again: the buttons are back. Under load they are not read at all.
                speed = 0
                ask("/live.json?spd=0")
                time.sleep(0.3)
                assert mockw.wheel_reads > reads
                mockw.set_did(0x4807, struct.pack(">H", int(5000 / 0.25)))
                time.sleep(0.8)
                ask("/live.json?spd=0")
                reads = mockw.wheel_reads
                time.sleep(0.5)
                assert mockw.wheel_reads == reads
                # Rejected by the column: telemetry goes on, reads stop for a while.
                mockw.set_did(0x4807, struct.pack(">H", int(800 / 0.25)))
                time.sleep(0.5)
                ask("/live.json?spd=0")
                mockw.set_did(0xD081, None)
                time.sleep(1.0)
                reads = mockw.wheel_reads
                assert full_rate(), "telemetry slowed down by a column that does not answer"
                assert mockw.wheel_reads == reads
            finally:
                procw.kill()
                procw.wait()
                mockw.close()
    print("STEERING WHEEL ASSERTIONS PASSED!")

    # Test 2: Dashcam auto-rotation deletes oldest f10_*.csv (both YYYYMMDD and HHMMSS_sNN formats), preserves non-log files
    with tempfile.TemporaryDirectory(prefix="bmw_obd_rot_") as td:
        log_dir = Path(td) / "bmw-logs"
        log_dir.mkdir()
        old1 = log_dir / "f10_20250101_080000.csv"
        old2 = log_dir / "f10_104212_s01.csv"
        keep = log_dir / "notes_keep.txt"
        old1.write_text("old1\n")
        old2.write_text("old2\n")
        keep.write_text("do not delete\n")

        s2 = socket.socket()
        s2.bind(("127.0.0.1", 0))
        hp2 = s2.getsockname()[1]
        s2.close()

        proc2 = subprocess.Popen(
            [str(bin_path), "--host", "127.0.0.1", "--port", "1",
             "--http-port", str(hp2), "--usb-dir", td,
             "--usb-rotate-high", "0.0", "--usb-rotate-low", "0.0"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True
        )
        try:
            rot_data = None
            for _ in range(30):
                time.sleep(0.1)
                try:
                    with urllib.request.urlopen(f"http://127.0.0.1:{hp2}/live.json", timeout=1.0) as r:
                        rot_data = json.loads(r.read().decode())
                        if rot_data.get("usb_rot", 0) >= 2:
                            break
                except Exception:
                    pass
            assert rot_data is not None and rot_data["usb_rot"] >= 2, f"Rotation failed: {rot_data}"
            assert not old1.exists() and not old2.exists(), "Old f10_*.csv were not rotated!"
            assert keep.exists(), "FORBIDDEN: non-log file was deleted!"
            print(f"ROTATION TEST PASSED: usb_rot={rot_data['usb_rot']}, non-log file preserved!")
        finally:
            proc2.send_signal(signal.SIGTERM)
            proc2.wait(timeout=3.0)

    # Test 3: JLY Linux 1970 RTC naming + 2.5s wait & fallback rename
    # 3A: Wait up to 2.5s then receive 19700101_104212 at ~0.4s -> f10_104212_s01.csv (and collision -> _s02.csv)
    with tempfile.TemporaryDirectory(prefix="bmw_obd_rtc1970_") as td:
        log_dir = Path(td) / "bmw-logs"
        log_dir.mkdir()
        (log_dir / "f10_104212_s01.csv").write_text("previous session\n")

        mock3 = MockThorServer()
        s3 = socket.socket()
        s3.bind(("127.0.0.1", 0))
        hp3 = s3.getsockname()[1]
        s3.close()

        proc3 = subprocess.Popen(
            [str(bin_path), "--host", "127.0.0.1", "--port", str(mock3.port),
             "--http-port", str(hp3), "--usb-dir", td, "--sim-rtc-1970"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True
        )
        try:
            # Before ?rtc= is sent (<2.5s), daemon must wait and NOT create f10_sess_*.csv prematurely
            time.sleep(0.4)
            with urllib.request.urlopen(f"http://127.0.0.1:{hp3}/live.json", timeout=1.0) as r:
                pre_data = json.loads(r.read().decode())
            assert pre_data["csv_ok"] == 0, f"Expected daemon to wait for first ?rtc=, got {pre_data}"

            # Now send 19700101_104212 like JLY cluster does (1970 date, real time 10:42:12)
            for _ in range(30):
                time.sleep(0.1)
                with urllib.request.urlopen(
                    f"http://127.0.0.1:{hp3}/live.json?rtc=19700101_104212", timeout=1.0
                ) as r:
                    d3 = json.loads(r.read().decode())
                    if d3.get("csv_ok") == 1 and d3.get("csv_rows", 0) >= 2:
                        break
            assert d3["csv_name"] == "f10_104212_s02", f"Expected f10_104212_s02, got {d3['csv_name']}"
            assert (log_dir / "f10_104212_s02.csv").is_file()
            print(f"RTC 1970 WAIT+NAMING TEST PASSED: {d3['csv_name']}.csv")
        finally:
            proc3.send_signal(signal.SIGTERM)
            proc3.wait(timeout=3.0)
            mock3.close()

    # 3B: Date >= 2024 from mcu_rtc -> f10_20261128_184512.csv
    with tempfile.TemporaryDirectory(prefix="bmw_obd_rtc2026_") as td:
        mock4 = MockThorServer()
        s4 = socket.socket()
        s4.bind(("127.0.0.1", 0))
        hp4 = s4.getsockname()[1]
        s4.close()

        proc4 = subprocess.Popen(
            [str(bin_path), "--host", "127.0.0.1", "--port", str(mock4.port),
             "--http-port", str(hp4), "--usb-dir", td, "--sim-rtc-1970"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True
        )
        try:
            d4 = None
            for _ in range(30):
                time.sleep(0.1)
                try:
                    with urllib.request.urlopen(
                        f"http://127.0.0.1:{hp4}/live.json?rtc=20261128_184512", timeout=1.0
                    ) as r:
                        d4 = json.loads(r.read().decode())
                        if d4.get("csv_ok") == 1 and d4.get("csv_rows", 0) >= 2:
                            break
                except Exception:
                    pass
            assert d4 is not None and d4["csv_name"] == "f10_20261128_184512", (
                f"Expected f10_20261128_184512, got {d4}"
            )
            assert (Path(td) / "bmw-logs" / "f10_20261128_184512.csv").is_file()
            print(f"RTC >=2024 NAMING TEST PASSED: {d4['csv_name']}.csv")
        finally:
            proc4.send_signal(signal.SIGTERM)
            proc4.wait(timeout=3.0)
            mock4.close()

    # 3C: If ?rtc= arrives AFTER the 2.5s timeout (e.g. 3.0s splash delay), rename fallback f10_sess_* -> f10_094909_s01
    with tempfile.TemporaryDirectory(prefix="bmw_obd_rtcrename_") as td:
        mock5 = MockThorServer()
        s5 = socket.socket()
        s5.bind(("127.0.0.1", 0))
        hp5 = s5.getsockname()[1]
        s5.close()

        proc5 = subprocess.Popen(
            [str(bin_path), "--host", "127.0.0.1", "--port", str(mock5.port),
             "--http-port", str(hp5), "--usb-dir", td, "--sim-rtc-1970"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True
        )
        try:
            # Wait >2.5s without sending ?rtc= so fallback CSV opens
            d5_fb = None
            for _ in range(40):
                time.sleep(0.1)
                try:
                    with urllib.request.urlopen(f"http://127.0.0.1:{hp5}/live.json", timeout=1.0) as r:
                        d5_fb = json.loads(r.read().decode())
                        if d5_fb.get("csv_ok") == 1 and d5_fb.get("csv_rows", 0) >= 1:
                            break
                except Exception:
                    pass
            assert d5_fb is not None and d5_fb["csv_name"].startswith("f10_sess_"), (
                f"Expected fallback f10_sess_* after 2.5s, got {d5_fb}"
            )

            # Now send ?rtc=19700101_094909 -> daemon must rename the early CSV!
            d5 = None
            for _ in range(20):
                time.sleep(0.1)
                with urllib.request.urlopen(
                    f"http://127.0.0.1:{hp5}/live.json?rtc=19700101_094909", timeout=1.0
                ) as r:
                    d5 = json.loads(r.read().decode())
                    if d5.get("csv_name") == "f10_094909_s01":
                        break
            assert d5 is not None and d5["csv_name"] == "f10_094909_s01", f"Expected rename to f10_094909_s01, got {d5}"
            log_dir5 = Path(td) / "bmw-logs"
            assert (log_dir5 / "f10_094909_s01.csv").is_file()
            assert not list(log_dir5.glob("f10_sess_*.csv")), "Old fallback file still exists after rename!"
            print(f"RTC LATE RENAME TEST PASSED: {d5['csv_name']}.csv")
        finally:
            proc5.send_signal(signal.SIGTERM)
            proc5.wait(timeout=3.0)
            mock5.close()


if __name__ == "__main__":
    main()
