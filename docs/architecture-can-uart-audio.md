# Cluster Architecture: UART, PT-CAN Limits, THOR Wi-Fi & Native ALSA Audio

## 1. Hardware & Software Split (Allwinner T507 + STM32 MCU)

The JLY BMW F10 digital cluster is a two-processor system:

1. **Application Processor:** Allwinner T507 (ARM64 Cortex-A53 running embedded Linux + Qt 5.14.2 `Launcher` at `1920x720`, OpenGL GPU accelerated).
2. **CAN Co-processor:** STM32 Cortex-M MCU connected directly to BMW PT-CAN (`500 kbps`).

Linux has **no SocketCAN interface**. Every CAN signal seen by Qt/QML arrives over `/dev/ttyS2` (`115200 8N1`) using framed `0x2E <cmd> <flags> <len> <payload> <checksum>` packets decoded by `libVehicleEvent.so` into `mGlobalId.item` (`g.*`).

### Why Direct PT-CAN Diagnostics Cannot Run From Linux Alone

Static disassembly of the STM32 CAN RX dispatcher (`jly_can_1261_1297.250523_v20.bin`) shows:
- Only **62 explicit CAN IDs** (`0x001`..`0x6F0`) plus the **Check-Control range `0x580..0x5FF`** are parsed.
- All other CAN IDs—including **`0x612` (DME UDS diagnostic responses)**—are dropped by the STM32 before reaching UART.
- UART TX from Linux only exposes predefined cluster state commands and the `0xFD` debug shell.

Because the MCU does not expose raw CAN frame passthrough, high-rate DME & ZF 8HP telemetry (`15.3 Hz`) is acquired over Wi-Fi via a **THOR Wi-Fi ENET** OBD adapter (`CanAdapterElm` on `192.168.4.1:23`) and fused seamlessly with the cluster's native 60 Hz MCU signals (`speed`, `gear`, `driverMode`, `fuel`, `odo`, `outTemp`, `oil_p`).

> **Future CANable option:** An inline USB-CAN adapter (`gs_usb` / `slcan`) attached to the cluster's USB port and tapped into PT-CAN pins 6/12 can query `0x6F1 12 ... -> 0x612 F1 ...` directly without Wi-Fi, provided the target kernel exposes `gs_usb` or `cdc_acm`.

---

## 2. THOR Wi-Fi OBD Engine (`bmw_obd_daemon`)

- **Binary:** Static ARM64 musl C executable (`-O2 -Wall -Wextra -Wstack-usage=8192`), zero runtime library dependencies.
- **Wi-Fi lifecycle (`obd_ctl.sh`):** Uses `p2p0` with `wlan0` down (matching the cluster's built-in Realtek `8733bs` STA path) **only while the `LOGGING` theme is active**. Switching back to any stock BMW style (or via `4x DSC`) sends `SIGTERM`, cleanly releases `2C 03 F3 00`, flushes/fsyncs the CSV, closes TCP port 23, and stops Wi-Fi so MHD/xHP/BimmerLink/ISTA have exclusive access.
- **Strictly read-only UDS:**
  - `0x2C 0x01 0xF3 0x00` dynamically defines a single fast RAM-read packet (`38` DME DIDs in 2 chunks) polled at ~15 Hz (`~60 ms` median), plus `6` ZF 8HP45 EGS DIDs (`0xDA12`, `0x413A`, `0x4140`) and IBS battery `SoH`/`SoC` (`0x4023` with `0x5916`/`0x460F` fallbacks).
  - Read-only fault reader (`UDS 0x19 0x02 0x0C`) runs at session start and every 60 s **only at low load** (`RPM < 2200`, `pedal < 15%`), never during WOT pulls.
  - Zero `0x14` Clear-DTC, zero EEPROM writes, zero adapter reset (`FF FF`).
- **USB CSV & Crash Safety:**
  - Writes a 95-column unified CSV (`f10_YYYYMMDD_HHMMSS.csv`) and `/bmw-logs/dme_dtc.log` to the USB flash drive.
  - `fflush()` + `fsync()` on header creation and every 2–5 s to prevent FAT32 truncation on sudden ignition off.
  - Dashcam-style auto-rotation: when USB usage reaches `>= 95%`, deletes oldest `f10_*.csv` files down to `< 85%` without touching the active log or user files.

---

## 3. Native ALSA Audio (`shift_play`)

The cluster's Qt runtime ships without `QtMultimedia` audio plugins (`plugins/` only contains `generic/`), so QML `SoundEffect` stays silent. Disassembly of `libVehicleEvent.so` (`AlarmSound::open_pcm`) revealed that all factory chime `.wav` files are played via `libasound.so.2` directly to ALSA PCM device **`plug:softvol-music`** (`dmix` + `softvol`, `S16_LE`, 2 channels, `48000 Hz`, buffer 4096 frames).

`obd-daemon/shift_play.c` compiles to a ~12 KB ARM64 ELF linked against unversioned `libasound.so.2` and `libc.so.6@GLIBC_2.17` stubs (`build_shift_play.sh`) with zero `aplay`/`tinyplay` dependency, allowing `shift_beep.sh` to play crisp `SHIFT!` and `4x DSC` confirmation chimes non-blockingly over the car speakers.
