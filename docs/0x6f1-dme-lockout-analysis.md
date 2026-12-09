# Root Cause Analysis: Why JLY Digital Clusters Lock Out BMW DME Diagnostics (`0x6F1` Clear-DTC Burst)

## Summary

BMW F-series owners using JLY digital instrument clusters (Allwinner T507 Linux + STM32 CAN MCU) frequently encounter a puzzling symptom:

- With **ignition ON / engine OFF**, diagnostic tools (**BMW ISTA**, **MHD Flasher**, **BimmerLink**, **xHP**) connect to the DME normally.
- On the **first engine start after a cold power-up / sleep wake**, ~10 seconds after cranking, the **DME (`ECU 0x12`) stops responding** over ENET/OBD (ISTA `S 0392` timeout), while **EGS (`0x18`)** and **ZGM (`0x10`)** continue responding normally.
- On a **second engine start** without letting the cluster sleep/reset, DME diagnostics work fine.

Using a `gs_usb` CANable adapter in strict `listen-only` mode on the PT-CAN bus (`500 kbps`) behind connector `A71*1B` (Pin 6 CAN-H, Pin 12 CAN-L) and static analysis of the cluster's STM32 MCU firmware, we captured the exact mechanism down to the millisecond.

---

## 1. Physical Bus & Hardware Checks

- **Cluster internal termination:** ~106 Ω measured across male connector pins 6 and 12 (unplugged). The cluster has internal termination; missing termination is **not** the cause.
- **PT-CAN bus health:** 0 bus errors (`err=0`) across >130,000 captured PT-CAN frames.

---

## 2. Millisecond Capture Timeline (Cold MCU Boot, Zero ENET Traffic)

With the ENET cable disconnected completely:

1. **`T + 0.000 s`** — Engine starts.
2. **`T + 10.325 s`** — ZGM sends its normal post-start diagnostic scan frame on PT-CAN:
   ```text
   can0  6F0   [5]  DF 03 22 F1 01
   ```
3. **`T + 10.460 s` (+135 ms)** — **The JLY cluster MCU transmits an unprompted UDS `ClearDiagnosticInformation` (`0x14 FF FF FF`) burst on `0x6F1`**, targeting **23 ECU addresses** spaced 500 ms apart, **starting with the DME (`0x12`)**:
   ```text
   can0  6F1   [6]  12 04 14 FF FF FF
   can0  612   [8]  F1 03 7F 14 78 AA AA AA
   can0  612   [8]  F1 01 54 AA AA AA AA AA
   ```
4. **Full 23-ECU target list (`T + 10.46 s` → `T + 21.49 s`):**
   `0x12` (DME), `0x17` (EKPS), `0x18` (EGS), `0x5E` (GWS), `0x1C`, `0x29`, `0x30`, `0x00`, `0x01` (**ACSM Airbag**), `0x02`, `0x10` (ZGM), `0x4D`, `0x4E`, `0x56`, `0x63`, `0x64`, `0x67`, `0x72`, `0x78`, `0x40`, `0x2A` (EMF), `0x6D`, `0x6E`.
   On the test vehicle (BMW F10 535i N55), `0x12` (DME), `0x17` (EKPS), `0x18` (EGS), `0x5E` (GWS), `0x01` (ACSM), and `0x2A` (EMF) actively replied `0x54` (positive Clear-DTC response).
5. **Resulting lockout:** Once the DME processes a direct `0x6F1` UDS `0x14` request from source address `0xF1` over PT-CAN, it stops answering routed ZGM/ENET diagnostic queries (`S 0392` timeout), while EGS (`0x18`) and ZGM (`0x10`) remain reachable.

### Second-Start Counter-Proof

Shutting the engine/ignition off for ~5 seconds (without disconnecting the cluster or letting the car sleep) and restarting:
- `6F0 DF 03 22 F1 01` is sent by ZGM as usual.
- **0 frames on `0x6F1`** are emitted by the cluster.
- DME responds `OK (62 F1 90 ...)` continuously over ENET.

---

## 3. STM32 MCU Firmware Mechanism (`Jly Bmwf10 v1.2`)

Static analysis of the extracted STM32 application binary (`jly_can_1261_1297.250523_v20.bin`, 233,156 bytes, Cortex-M Thumb-2, app base `0x08003000`, `May 23 2025 14:10:42`, version tag `JLY@BWM.1261.V10` / `1261.V02.L`) confirms the exact state machine:

1. **Global state block (`0x200016D0`):** Zeroed (`memset(0x200016D0, 0, 0x2f4)`) **only once at cold MCU reset**.
2. **RX trigger on `0x6F0`:** Matches DLC = 5 against `DF 03 22 F1 01` (offset `0x0801a6f8`). Sets bit 5 of `*(uint8_t*)0x200016D0 |= 0x20`.
3. **500 ms timer loop:** Reads `idx = *(uint8_t*)0x200016D2`. While `idx < 23` (`0x17`), it fetches `ecu = ecu_list[idx]` from the 23-byte table at `0x0801a700`, increments `0x200016D2`, and transmits `6F1 [6] <ecu> 04 14 FF FF FF`.
4. **Why the second start works:** Once `0x200016D2` reaches `23` (`0x17`), it is never reset until the next cold MCU power-down. There is no user setting or menu flag to disable it.

---

## 4. Software-Only Volatile SRAM Fix (Zero Flash Risk)

The cluster's Linux host communicates with the STM32 over `/dev/ttyS2` (`115200 8N1`). Command `0xFD` routes ASCII commands ending in `.shell` directly to the MCU's internal debug shell without requiring an unlock PIN or reboot, including `mmw u8 <hex_addr> <hex_val>`.

Sending:
```text
mmw u8 200016D2 17.shell
```
pre-saturates `*(uint8_t*)0x200016D2 = 0x17` (23) in **volatile SRAM** before ZGM sends `0x6F0`. When the 500 ms timer runs, `idx >= 23` returns immediately and **zero `0x6F1` frames are transmitted**.

- **Zero flash writes** (no risk of bricking the STM32 bootloader).
- **100% reversible** (delete `/etc/init.d/S20dme_fix` and power-cycle).
- **Important version safety warning:** `0x200016D2` applies **only** to `jly_can_1261_1297.250523_v20.bin`. Our public [`dme-fix/S20dme_fix`](../dme-fix/S20dme_fix) and [`LoggingBootstrap.qml`](../cluster-ui/etc/logging/LoggingBootstrap.qml) enforce explicit version verification / opt-in before writing.

---

## 5. Bonus Firmware Findings

- **Why CAN ID `0x330` reports `100 km` (do NOT patch):** The STM32 clamps odometer broadcasts on `0x330` to `5 <= km <= 100`. On BMW F10, CAS4 and KOMBI synchronize upward to the highest mileage seen; clamping `0x330` prevents an aftermarket cluster from ever overwriting CAS4 mileage or triggering a tamper dot.
- **Why `D016DD` appears in ICM fault memory:** The cluster's `0x393` driving-dynamics frame transmission builds the payload without computing a valid BMW CRC8 checksum, triggering an informational `D016DD` fault in ICM (no dash warning light).
