# BMW F10 JLY Digital Cluster — `0x6F1` DME Lockout Fix & 15 Hz Open-Source Telemetry

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Live Interactive Demo](https://img.shields.io/badge/Live%20Demo-GitHub%20Pages-00C8FF)](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/)

Open-source reverse-engineering findings, PT-CAN root-cause fix for the **BMW DME diagnostic lockout (`0x6F1` Clear-DTC burst)**, a **15.3 Hz read-only THOR Wi-Fi OBD daemon in C**, a custom **1920x720 QML PRO Telemetry & 14-item Maintenance UI**, and native **ALSA shift audio** for JLY Allwinner T507 BMW F10 digital clusters.

> **[Launch the Live Interactive Web Demo (Real F10 Road Data Replay)](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/)**
>
> **[Watch Real In-Car Cluster Videos (Muted MP4)](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/videos.html)**

---

## v5.5.3 · [Style previews and controls](docs/styles/README.md)

Daily, Sport and Logging are separate menu entries. All use the same acquisition process and show the native cruise setpoint when available. All three show the MHD map slot once it has been read from the tach needle in the MHD+ menu. The cluster sends no map commands. See the [offline trip register](docs/trips.md) for private historical comparisons.

Version 5.3 keeps the first 176 CSV columns and appends four ages, IBS current and temperature, water pump speed request and current, and signed boost deviation (actual minus target). A single additional DME read is scheduled every 20 ticks when the primary read succeeds, rotating through four inputs. Unavailable readings are empty. The deviation requires a common block no older than 250 ms. Validate rates and signal scales on the vehicle. See [event review and historical trends](docs/trips.md).

The scheduler targets MAF and EGS gear every 20 ticks, each cylinder’s rough running every 60 ticks and each remaining slow DME signal every 320 ticks. A failed priority read backs off for 10 seconds. These are polling intervals, not guaranteed rates. Check actual periods on the vehicle. EGS gear uses 0 for neutral, 1–8 for forward gears, 10 for reverse and -1 for unavailable. Earlier logs may contain placeholder zeros.

CSV files append *_age_ms fields for each input source, measured from the last successful decode to sampling with the monotonic clock. -1 indicates unavailable. Values may remain cached across disconnections. Check validity flags and age together. Shaft speeds, clutch pressure arrays and clutch time arrays each share a timestamp per payload. Derived quantities inherit the ages of their inputs. MCU ages measure receipt from the display, not the underlying sensor update.

The recorder buffers up to 90 seconds or 2,048 samples, whichever comes first. Unsynced rows can be replayed twice after an ambiguous USB failure. Power loss discards pending RAM data. These changes have host tests and still require in-car validation. The videos below show earlier builds.

## Real In-Car Demo Videos (Muted)

Unedited footage filmed directly on the JLY Allwinner T507 cluster installed in a BMW F10 535i (audio & camera metadata stripped):

| Live Road Telemetry (15–17 Hz THOR Wi-Fi, 7 s) | 14-Item BC-Stalk Maintenance Menu (26 s) |
| :---: | :---: |
| [![Live Road Telemetry](docs/videos/live-driving-poster.jpg)](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/videos.html) | [![14-Item Maintenance Menu](docs/videos/maintenance-menu-poster.jpg)](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/videos.html) |
| [Watch on GitHub Pages](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/videos.html) &bull; [Direct MP4](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/videos/live-driving-telemetry.mp4) | [Watch on GitHub Pages](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/videos.html) &bull; [Direct MP4](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/videos/maintenance-menu-demo.mp4) |

---

## What Is Solved & Included

### 1. The `0x6F1` DME Diagnostic Lockout Discovery & Fix (`dme-fix/`)
Many BMW F-series owners with aftermarket digital clusters report that **MHD**, **BimmerLink**, **xHP**, and **BMW ISTA** time out on the DME (`S 0392`) whenever the engine is running after a cold start—while EGS and ZGM still respond.

We captured the PT-CAN bus (`500 kbps`, `listen-only`) and analyzed the STM32 MCU firmware:
- ~10.3 seconds after engine start on a cold MCU boot, ZGM sends `0x6F0 DF 03 22 F1 01`.
- **135 ms later**, the cluster MCU fires a hidden burst of **23 UDS `ClearDiagnosticInformation` (`0x6F1 <ecu> 04 14 FF FF FF`)** frames at 500 ms intervals—starting with **DME (`0x12`)** and even clearing **ACSM Airbag (`0x01`)**.
- Once the DME receives that direct `0x14` request on PT-CAN, it stops answering routed ZGM/ENET diagnostics for the rest of the drive cycle.

This repo provides:
- **Full PT-CAN capture timeline & STM32 technical write-up:** [`docs/0x6f1-dme-lockout-analysis.md`](docs/0x6f1-dme-lockout-analysis.md) (including why `0x330` clamps at `100 km` and why `D016DD` appears in ICM).
- **Zero-modification double-start workaround** (works on every firmware version).
- **Version-gated volatile SRAM init script** ([`dme-fix/S20dme_fix`](dme-fix/S20dme_fix)) that pre-saturates the MCU loop counter in RAM (`0x200016D2 = 0x17`) with **zero flash writes**.

### 2. Native 15.3 Hz THOR Wi-Fi OBD Daemon (`obd-daemon/`)
- Static ARM64 musl C daemon ([`obd-daemon/bmw_obd_daemon.c`](obd-daemon/bmw_obd_daemon.c)) connecting to `THOR_WiFi` (`192.168.4.1:23`) **while a custom style is active**, releasing TCP 23 on return to a stock style.
- **Strictly read-only UDS:** uses `0x22` + RAM-only `0x2C 0xF300` (38 DME DIDs + 6 ZF 8HP45 EGS DIDs + IBS battery `SoH`/`SoC`), plus low-load fault reading (`0x19 0x02 0x0C`). Zero `0x14` Clear-DTC, zero EEPROM writes.
- Writes a **periodically synced CSV** + dedicated `dme_dtc.log` to USB with dashcam-style auto-rotation (`>=95% -> <85%`).
- Includes [`obd-daemon/shift_play.c`](obd-daemon/shift_play.c), a ~12 KB native ARM64 ALSA player targeting `plug:softvol-music` (`dmix`) so `SHIFT!` and `4x DSC` chimes play cleanly through the factory speakers without `aplay`/`tinyplay`.

### 3. 1920x720 QML PRO Telemetry & 14-Item Maintenance Tracker (`cluster-ui/`)
- **Bezel-calibrated layout** tailored to the BMW F10 dashboard hood curvature.
- **Thermal Trinity & Dynamic Redline:** Engine Oil, Coolant (Sport target `80 C` with `76 C` hysteresis), and ZF 8HP45 ATF (`70 C` warm-up gate), dynamically capping cold redline and switching to **Throttle % + Throttle-Cut detector** once warm.
- **6-Cylinder Timing Retard & Misfire Grid (`C1–C6`)** with 4 s peak hold and load-filtered misfire alerts.
- **Pre-throttle Boost (BAR)** with Overboost warning + **RPM-linked Oil Pressure (BAR)** guard + **Battery IBS SoH/SoC**.
- **Instant `4x DSC` toggle:** 4 quick DSC presses enter/exit `LOGGING` while restoring the exact original DSC/Traction mode.
- **Stock BMW Theme Overlays:** adds real numeric readouts (`C/F`, `V`, `Oil %`) and 4-color thermal bars on top of factory cluster styles.
- **14-Item BC-Stalk Maintenance Manager:** track Oil, Spark Plugs, 8HP ATF, Diff, Filters, Pads, Coolant, Belt, Inspection, and custom items directly with the BC stalk button, with Check-Control startup banners and USB JSON backup/import.

---

## Architecture

```text
BMW PT-CAN (500k) ──▶ STM32 MCU ──(/dev/ttyS2 UART)──▶ Qt 5.14 Launcher (1920x720)
                                                            │
                                                    Loader (SerialNumber.qml)
                                                            │
THOR Wi-Fi (OBD2) ──▶ bmw_obd_daemon (C, 15 Hz) ──(HTTP)────┴──▶ LoggingTheme.qml
   (p2p0 STA)               │                                    + MaintenanceOverlay
                            ▼                                    + shift_play (ALSA)
                    /bmw-logs/*.csv & dme_dtc.log
```

See [`docs/architecture-can-uart-audio.md`](docs/architecture-can-uart-audio.md) and [`docs/installation.md`](docs/installation.md) for full details.

---

## Repository Structure

```text
├── cluster-ui/          # Original QML UI, maintenance JS, shell scripts, WAV/PNG assets & Node tests
├── dme-fix/             # Version-gated S20dme_fix init script & safety documentation
├── docs/                # GitHub Pages interactive demo (index.html), real in-car videos (videos.html, videos/) & docs
├── obd-daemon/          # C THOR Wi-Fi OBD daemon, ALSA shift_play, build script & Python integration suite
└── tools/               # Idempotent SerialNumber.qml patcher, USB packager, demo builder & leak auditor
```

> **Note:** No vendor-copyrighted binaries, proprietary firmware dumps, commercial fonts, vendor passwords, or personal vehicle identifiers are included in this repository.

---

## Quick Verification (Host Tests)

```bash
make test
```

Runs:
1. C daemon compilation (`-O2 -Wall -Wextra -Wstack-usage=8192`) + full mock-THOR TCP integration test (`obd-daemon/test_daemon.py`).
2. `shift_play.c` host x86_64 mock-ALSA WAV playback & error-path test (`obd-daemon/build_shift_play.sh`).
3. Maintenance tracker ES5 unit test suite (`cluster-ui/tests/test_maintenance.js`).
4. Packaging & `SerialNumber.qml` patcher/rollback tests.
5. Automated leak/copyright/safety audit (`tools/audit_public_release.py`).

---

## Safety & Legal Disclaimer

This project is provided **for educational, diagnostic, and personal vehicle telemetry purposes**, **"AS IS"** without warranty of any kind under the GNU General Public License v3.0.

- Writing to SRAM addresses such as `0x200016D2` is **strictly firmware-specific** (`jly_can_1261_1297.250523_v20.bin`). Never bypass the version verification gates on an unverified MCU build.
- Always test cluster updates on the bench or with ignition ON (engine OFF) and keep a working rollback backup.
- All trademarks (`BMW`, `ZF`, `THOR`, `MHD`, `BimmerLink`, `xHP`, `ISTA`, `JLY`) belong to their respective owners.

---

## Riepilogo in Italiano

Questo repository pubblica in **Open Source (GPLv3)** tutte le scoperte e il software sviluppato per il quadro digitale cinese **JLY su BMW F10 (535i N55 + ZF 8HP45)**:
- **Analisi e soluzione del blocco diagnosi DME (`0x6F1`):** dimostrazione su bus PT-CAN e firmware STM32 del perché i quadri JLY bloccano MHD / BimmerLink / ISTA al primo avviamento a freddo, più soluzione software reversibile senza flash dell'MCU (con controllo di versione di sicurezza) e workaround a costo zero.
- **Telemetria PRO a 15 Hz via THOR Wi-Fi (`bmw_obd_daemon`):** demone C ARM64 in sola lettura rigorosa (`UDS 0x22 / 0x2C`), log CSV a 95 colonne su chiavetta USB con rotazione automatica, lettura errori DME (`dme_dtc.log`) e rilascio pulito del THOR all'uscita.
- **Interfaccia QML 1920x720 + Audio ALSA nativo + Manutenzioni da tasto BC:** layout calibrato sulla palpebra F10, Trinità Termica con limitatore dinamico, toggle istantaneo **`4x DSC`**, bip di cambiata sugli altoparlanti di serie e scadenzario a 14 manutenzioni.
- **[Prova subito la Demo Interattiva live nel browser](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/)** e **[guarda i video reali in auto (senza audio)](https://federico-cyber.github.io/bmw-f10-jly-cluster-telemetry/videos.html)**.

---

## Author & Credits

Created by **Federico Battistella** — **[A.R. AUTO Ricambi](https://arautoricambi.com)**

Released under the **GNU General Public License v3.0 ([LICENSE](LICENSE))**.
