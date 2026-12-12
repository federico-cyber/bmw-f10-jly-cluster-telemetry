---
name: verify
description: Verify cluster telemetry changes off the vehicle.
---
# Verifica del branch

- Run make test-daemon test-maintenance test-obd-ctl test-tools in a disposable checkout. Check CSV output, rotation, maintenance and persistence. Use real archived drives read-only for offline analysis, never put them in the repository.
- For UI changes load LoggingTheme.qml with Qt Quick software rendering, compare 1920x720 and a half-size preview, check warnings, missing data, mode controls and alert fallback. Do not connect a diagnostic adapter.
- Cross-build with make build-aarch64 using the local musl toolchain. Check ELF architecture. Keep encrypted packages, stock files, fonts, credentials and captures private.

## Verifica live

Check published source revision and archive verification, then check version, alerts, recording, controls and rollback availability on the parked vehicle when connected. Report any missing hardware checks separately. Never issue diagnostic writes or change firmware for verification.
