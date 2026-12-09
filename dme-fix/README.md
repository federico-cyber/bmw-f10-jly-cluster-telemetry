# Fixing the JLY `0x6F1` DME Diagnostic Lockout

On affected BMW F10 JLY digital clusters, the STM32 MCU listens for the ZGM diagnostic scan `0x6F0 DF 03 22 F1 01` (~10.3 s after engine start on a cold MCU boot) and fires a burst of 23 UDS `ClearDiagnosticInformation` (`0x6F1 <ecu> 04 14 FF FF FF`) frames at 500 ms intervals—starting with DME (`0x12`) and including ACSM airbag (`0x01`). That locks the DME out of ENET/OBD diagnostics (`S0392` timeout in ISTA/MHD/BimmerLink) for the remainder of the drive cycle.

See [`docs/0x6f1-dme-lockout-analysis.md`](../docs/0x6f1-dme-lockout-analysis.md) for the full PT-CAN capture timeline and firmware analysis.

---

## Three Ways to Avoid the Lockout (Ordered by Safety)

### Option 1: Zero-Modification Double-Start Workaround (Works on All Versions)
No software changes or cluster access required:
1. Start the engine and wait ~20 seconds (or drive normally).
2. Turn off the ignition for ~5 seconds (do **not** let the car go into deep sleep).
3. Restart the engine. Because the MCU clear-index counter is already saturated at `23` (`0x17`) and is only cleared on cold MCU power-up, the cluster sends **zero** `0x6F1` frames and the DME remains reachable over ENET/OBD.

> **Note:** For DME/EGS flashing (MHD/xHP), always use maximum caution (or swap back the stock cluster) until your setup is verified on the bench/car.

---

### Option 2: Volatile SRAM Init Script (`S20dme_fix`) — Zero Flash Writes
On verified MCU firmware **`jly_can_1261_1297.250523_v20.bin`** (`Jly Bmwf10 v1.2`, compiled `May 23 2025 14:10:42`, version tag `JLY@BWM.1261.V10` / `1261.V02.L`), the Clear-DTC loop index lives in volatile SRAM at `0x200016D2`.

Setting that single byte to `0x17` (`23`) via the MCU UART shell command (`mmw u8 200016D2 17.shell`) prevents the burst completely without flashing the STM32.

#### Safety Verification Gate
`dme-fix/S20dme_fix` **will NOT write to `/dev/ttyS2`** unless one of these is present:
- `/etc/mcu/jly_can_1261_1297.250523_v20.bin` on the cluster, **or**
- `/etc/dme_fix_mcu_verified` (created manually by you after confirming your MCU binary/version matches).

Never bypass this gate on an unverified MCU version (such as F30, E-series, or a different F10 MCU build): writing to an unknown SRAM offset can corrupt live MCU state.

#### Installation via ADB
1. Verify your cluster's MCU firmware version in `System Info` or over ADB (`/etc/mcu/`).
2. Confirm it matches `jly_can_1261_1297.250523_v20.bin` (`Jly Bmwf10 v1.2` / `May 23 2025`).
3. Push `S20dme_fix` to `/etc/init.d/S20dme_fix` (`chmod 755`) so it runs in `/etc/rcS` before `S22launcher`.
4. Create the opt-in verification flag if needed:
   ```sh
   touch /etc/dme_fix_mcu_verified
   ```
5. Reboot and inspect `/tmp/dme_fix.log`.
6. **Before any vendor MCU firmware update:** remove `/etc/init.d/S20dme_fix` and `/etc/dme_fix_mcu_verified` first so the old SRAM address is never used against a new binary.

---

### Option 3: Inline PT-CAN Hardware Filter
For a completely firmware-independent solution, place a dual-CAN inline filter module on the 2 PT-CAN wires behind the cluster connector (`A71*1B` Pin 6 CAN-H, Pin 12 CAN-L):
- Forward all frames `Car -> Cluster` unchanged.
- Drop `0x6F1` frames in the direction `Cluster -> Car`.
