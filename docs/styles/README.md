# Cluster styles · v5.2.0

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

The display shows **MHD MAP —** pending a verified source for the active slot. The [MHD+ guide](https://mhd-tuning.atlassian.net/wiki/spaces/MFS2/pages/11763743/MHD%2BSuite) describes the Current Map channel. Capture cluster_rpm and rpm together for comparison. The former is a sampled display input (-1 if unavailable). RPM alone cannot confirm the active map. The cluster sends no map switch commands.

## Host verification

Run make test and python3 tools/trips_test.py. With PyQt5 and the optional original fonts available locally, run the following from the repository root. Vendor thumbnails are absent from this repository and may generate warnings in the preview harness.

    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software JLY_PREVIEWS=/tmp/jly-previews python3 cluster-ui/tests/test_views.py

Use JLY_FONT_DIR for the directory containing the cluster fonts. Do not redistribute fonts or vehicle files. Verify a parked restart, saved style, native warnings, control behavior and the actual cruise indication before relying on a new build.
