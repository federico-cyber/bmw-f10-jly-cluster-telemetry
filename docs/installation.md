# Installation & Build Guide

## Prerequisites

- **Vehicle:** BMW F10 (tested on 535i N55 PWG `MEVD17.2` + `ZF 8HP45`). Other N55/F-series setups may need DID or redline adjustments in `obd-daemon/bmw_obd_daemon.c` and `cluster-ui/etc/logging/LoggingTheme.qml`.
- **Cluster:** JLY Allwinner T507 (`aarch64` Linux, Qt 5.14.2, `1920x720`).
- **OBD Adapter (for 15 Hz PRO Telemetry):** THOR Wi-Fi ENET adapter (`SSID: THOR_WiFi`, `192.168.4.1:23`). Without THOR connected, the cluster gracefully falls back to MCU-only telemetry (`RPM`, `Oil Temp`, `Coolant`, `Battery V`, `Oil Pressure %`, `Fuel`, `Gear`, `Speed`).
- **USB Drive:** FAT32-formatted USB stick for `/bmw-logs/` CSV recording & maintenance JSON backup.

---

## 1. Building the ARM64 Binaries

Cross-compile `bmw_obd_daemon` (static musl) and `shift_play` (glibc 2.17 + ALSA stub) on a Linux host:

```bash
# Run host unit & integration tests first
make test

# Build ARM64 binaries for the cluster (requires aarch64-linux-musl-gcc)
CROSS_CC=/path/to/aarch64-linux-musl-gcc \
CROSS_OBJDUMP=/path/to/aarch64-linux-musl-objdump \
make build-aarch64
```

This produces:
- `obd-daemon/bmw_obd_daemon_aarch64`
- `obd-daemon/shift_play_aarch64`

---

## 2. Installing the Cluster UI

> **Safety first:** Always back up your cluster's original `/etc/common/SerialNumber.qml` and `/etc/model` before modifying anything. Never flash third-party `.zip` packages you did not build from your own cluster's stock files.

### Method A: Direct Installation via ADB (Recommended)

Connect to the cluster over USB-C ADB (refer to your unit's service menu / ADB instructions):

```bash
# 1. Pull stock backups from the cluster
adb pull /etc/common/SerialNumber.qml ./SerialNumber.qml.stock
adb pull /etc/model ./model.stock

# 2. Push custom UI & assets
adb shell mkdir -p /etc/logging /etc/images/style/bmw
adb push cluster-ui/etc/logging/. /etc/logging/
adb push cluster-ui/assets/logging.png /etc/images/style/bmw/logging.png
adb push cluster-ui/assets/shift_beep.wav /etc/logging/shift_beep.wav
adb push obd-daemon/bmw_obd_daemon_aarch64 /etc/logging/bmw_obd_daemon
adb push obd-daemon/shift_play_aarch64 /etc/logging/shift_play
adb shell chmod +x /etc/logging/*.sh /etc/logging/bmw_obd_daemon /etc/logging/shift_play

# 3. Patch SerialNumber.qml idempotently (creates .bak-stock automatically)
cp SerialNumber.qml.stock SerialNumber.qml.work
./tools/patch_serial_number.sh apply SerialNumber.qml.work
adb push SerialNumber.qml.work /etc/common/SerialNumber.qml

# 4. Reboot cluster
adb reboot
```

### Method B: Building a USB Update Package (`JLY_Dash.zip`)

Using the stock `SerialNumber.qml` and `model` pulled from **your own cluster**, plus your cluster's USB update password:

```bash
JLY_ZIP_PASSWORD="<your_cluster_zip_password>" python3 tools/build_package.py \
  --stock-serial-qml ./SerialNumber.qml.stock \
  --stock-model ./model.stock
```

This generates two verified archives in `dist/`:
1. `dist/JLY_Dash.zip` — copy to the root of a FAT32 USB stick, plug into the cluster with ignition ON, wait for reboot, then **remove `JLY_Dash.zip`** from the stick.
2. `dist/JLY_Dash-rollback.zip` — rename to `JLY_Dash.zip` on USB to completely remove `/etc/logging`, remove `logging.png`, and restore your stock `SerialNumber.qml`.

---

## 3. Installing the `0x6F1` DME Lockout Fix (Optional)

Before installing `dme-fix/S20dme_fix`, read [`dme-fix/README.md`](../dme-fix/README.md) carefully and **verify your MCU firmware version**.

If your MCU matches `jly_can_1261_1297.250523_v20.bin` (`Jly Bmwf10 v1.2` / `May 23 2025`):
```bash
adb push dme-fix/S20dme_fix /etc/init.d/S20dme_fix
adb shell chmod 755 /etc/init.d/S20dme_fix
adb shell touch /etc/dme_fix_mcu_verified
adb reboot
```

Check `/tmp/dme_fix.log` via ADB to confirm `DME_FIX sent ok`.

---

## 4. Controls in the Car

- **`4x DSC` button presses** (within ~6.5 s): instantly toggles **LOGGING** telemetry ON/OFF while returning the DSC/Traction state to its exact starting mode, accompanied by a speaker chime.
- **`2x BC` stalk presses** (while in LOGGING): resets session peak values (`RPM`, `Boost`, `Timing`).
- **Vehicle -> Style menu:** select **LOGGING** alongside factory BMW styles.
- **Vehicle -> Maintenance menu:** navigate all 14 service intervals solely with the **BC stalk button** (short press = next / +1 digit, long press = open / confirm / advance digit). Optional USB import/export via `/bmw-logs/manutenzioni.json`.
