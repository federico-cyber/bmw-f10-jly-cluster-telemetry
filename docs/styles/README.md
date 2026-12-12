# Cluster styles · v5.1.0

Choose a separate style in Vehicle → Style. Switching between these entries keeps one telemetry session. Returning to a stock style stops it and releases THOR. The four-press shortcut still opens LOGGING from stock. No new BC gesture is registered. Only LOGGING handles the existing double-press peak reset. All styles retain the top strip and switch to full instruments on critical alerts.

The following Qt renders use synthetic inputs. Vehicle speed is 84 km/h and the selected cruise speed is 90 km/h. The cluster uses the native cruise setpoint or LIM target and shows dashes when a target is unavailable. These screenshots are host previews, not hardware validation.

## Daily
![Daily](Daily.png)

## Sport
![Sport with simulated MAP 2](Sport.png)

MAP 2 is a test fixture. Current production output is MAP — until the source can be verified. No active slot is inferred from RPM.

## MHD+
![MHD parked reference](Mhd.png)

This view shows a reference card only while stationary in P. It does not command a map switch. The [MHD+ guide](https://mhd-tuning.atlassian.net/wiki/spaces/MFS2/pages/11763743/MHD%2BSuite) describes the SET/LIM controls and the Current Map channel. Capture cluster_rpm and rpm together for comparison. The former is a sampled display input (-1 if unavailable), not a direct observation of the engine map.

## Logging
![Logging](Logging.png)

## Host verification

Run make test and python3 tools/trips_test.py. With PyQt5 and the optional original fonts available locally, run the following from the repository root. Vendor thumbnails are absent from this repository and may generate warnings in the preview harness.

    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software JLY_PREVIEWS=/tmp/jly-previews python3 cluster-ui/tests/test_views.py

Use JLY_FONT_DIR for the directory containing the cluster fonts. Do not redistribute fonts or vehicle files. Verify a parked restart, saved style, native warnings, control behavior and the actual cruise indication before relying on a new build.
