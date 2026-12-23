# Cluster styles · v5.5.3

Choose a separate style in Vehicle → Style. Switching between these entries keeps one telemetry session. Returning to a stock style stops it and releases THOR. The four-press shortcut still opens LOGGING from stock. No new BC gesture is registered. Only LOGGING handles the existing double-press peak reset. All styles retain the top strip and switch to full instruments on critical alerts.

The following Qt renders use synthetic inputs. Vehicle speed is 84 km/h and the selected cruise speed is 90 km/h. The cluster uses the native cruise setpoint or LIM target and shows dashes when a target is unavailable. These screenshots are host previews, not hardware validation.

## Daily
![Daily](Daily.png)

## Sport
![Sport](Sport.png)

## Logging
![Logging](Logging.png)

## MHD in all three styles

The footer keeps the MHD map indicator in the same position, including during alerts and peak resets. A previous MHD+ style selection opens Daily. No new control is assigned to BC.

The active slot is read from the tach needle. In the [MHD+ menu](https://mhd-tuning.atlassian.net/wiki/spaces/MFS2/pages/11763743/MHD%2BSuite) the DME drives the needle to slot x 1000 rpm; the logger recognises the menu when the cluster tach stays on a thousand for 0.7 s while the engine speed read from the DME differs by at least 150 rpm. The slot is stored in /etc/logging/mhd_map.state and restored at the next start. The cluster sends no map switch commands.

Limits: the badge shows **MHD MAP —** until the menu has been opened once with the adapter connected, and whenever DME data are not live. A reflash resets MHD to slot 1 without the cluster noticing: open the menu once afterwards. A slot chosen while the logger is offline is not seen. A slot whose thousand is within 150 rpm of the real engine speed (slot 1 at a cold 1000 rpm idle) is not read until the speeds part. With the engine off the needle of another menu page at 0 rpm cannot be told from a closed menu. The badge is grey while it shows the slot remembered from an earlier drive and cyan once the slot has been read since the logger started. Menu pages 2 and 3 use the same needle: a forced exhaust flap setting (1000 or 2000 rpm) is read as slot 1 or 2, so reopen page 1 afterwards; 0 rpm or a value above 4000 stops the reading until the menu is closed.

## Host verification

Run make test and python3 tools/trips_test.py. With PyQt5 and the optional original fonts available locally, run the following from the repository root. Vendor thumbnails are absent from this repository and may generate warnings in the preview harness.

    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software JLY_PREVIEWS=/tmp/jly-previews python3 cluster-ui/tests/test_views.py

Use JLY_FONT_DIR for the directory containing the cluster fonts. Do not redistribute fonts or vehicle files. Verify a parked restart, saved style, native warnings, control behavior and the actual cruise indication before relying on a new build.

## Steering wheel controls (experimental)

The right thumbwheel can drive the cluster menu. Off by default: build the package with `tools/build_package.py --wheel`, which adds `/etc/logging/wheel.on`. `--wheel-voice` adds the voice button too (`wheel_voice.on`). A package built without them removes the files.

- Menu open: turn to scroll, press to confirm, hold (0.7 s) to go back or to close the menu from its first level.
- Menu closed, parked only (below 3 km/h): press to open the menu. On Logging, hold (0.7 s) to reset the peaks, like the double click on BC. Turning does nothing: the style is changed from the menu.
- Voice button, only with `--wheel-voice`: a short press opens the menu, goes back or closes it. A long press is left free.
- They work only while Logging, Daily or Sport is active, because the buttons are read through the OBD adapter by `bmw_obd_daemon` (column module 0x02, UDS `22 D0 81`, read only).
- Reading them costs about 44 ms per cycle (13 Hz become 8-9), so with the menu closed they are read only when parked, and never above 3500 rpm or 50 % pedal. While moving, open the menu with the BC button, then the thumbwheel works in it. While the menu is open the engine data refreshes about once per second, so an alarm or the return to the full rate can come up to one second later, and the MHD map is not detected.
- The head unit still reacts to the voice button until its own coding is changed, so `--wheel-voice` is meant for after that.

Test with PyQt5 5.15.2: `QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software python3 cluster-ui/tests/test_wheel_menu.py`.
