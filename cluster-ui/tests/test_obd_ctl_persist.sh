#!/bin/sh
# Tests for obd_ctl.sh persistent log on the USB stick (bmw-logs/bmw_obd_live.log).
# Runs with busybox ash (as on the JLY) when available, else /bin/sh.
# Only the persist helper is exercised (via `obd_ctl.sh _persist_log`): the Wi-Fi supervisor
# loop needs the cluster's wpa_supplicant/8733bs stack and is not run here.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
CTL="$HERE/../etc/logging/obd_ctl.sh"
SH="sh"
if command -v busybox >/dev/null 2>&1; then SH="busybox ash"; fi

T=$(mktemp -d /tmp/obd_ctl_test.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/usb/bmw-logs"
export OBD_CTL_TEST=1
export OBD_CTL_USB_DIR="$T/usb"
export OBD_CTL_LOG_FILE="$T/bmw_obd.log"
export OBD_CTL_PERSIST_STAMP="$T/persist.stamp"
export OBD_CTL_ROTATED_MARK="$T/rotated"
LIVE="$T/usb/bmw-logs/bmw_obd_live.log"
NOW=$(cut -d. -f1 /proc/uptime)

fail() { echo "FAIL: $1"; exit 1; }

# 1. First persist of a boot rotates the previous boot's log, then copies the whole log
echo "previous boot" > "$LIVE"
echo "00:00:06 obd_ctl start invoked" > "$OBD_CTL_LOG_FILE"
$SH "$CTL" _persist_log
[ "$(cat "$T/usb/bmw-logs/bmw_obd_prev1.log")" = "previous boot" ] || fail "previous boot not rotated to prev1"
cmp -s "$OBD_CTL_LOG_FILE" "$LIVE" || fail "first persist did not copy the log"
[ ! -e "$T/usb/bmw-logs/.bmw_obd_live.tmp" ] || fail "temp file left behind"

# 2. Later persists in the same boot do not rotate again (stick mounted late, theme re-entered)
echo "00:00:10 restarting bmw_obd_daemon (stale or dead pid=42)" >> "$OBD_CTL_LOG_FILE"
$SH "$CTL" _persist_log force
[ ! -e "$T/usb/bmw-logs/bmw_obd_prev2.log" ] || fail "rotated twice in the same boot"
cmp -s "$OBD_CTL_LOG_FILE" "$LIVE" || fail "forced persist did not append the new line"

# 3. Unforced persist inside the min interval waits (no FAT churn)
echo "00:00:40 heartbeat daemon=42" >> "$OBD_CTL_LOG_FILE"
size=$(wc -c < "$LIVE" | tr -d ' ')
printf '%s %s\n' "$size" "$NOW" > "$OBD_CTL_PERSIST_STAMP"
$SH "$CTL" _persist_log normal
grep -q "heartbeat" "$LIVE" && fail "unforced persist ignored the min interval"

# 4. Unforced persist after the interval appends only the new bytes
printf '%s %s\n' "$size" "0" > "$OBD_CTL_PERSIST_STAMP"
$SH "$CTL" _persist_log normal
cmp -s "$OBD_CTL_LOG_FILE" "$LIVE" || fail "grown log not appended after the interval"
[ "$(grep -c restarting "$LIVE")" = "1" ] || fail "old bytes written twice"

# 5. A /tmp log that shrank (new log) is rewritten as a whole
echo "fresh" > "$OBD_CTL_LOG_FILE"
$SH "$CTL" _persist_log force
cmp -s "$OBD_CTL_LOG_FILE" "$LIVE" || fail "shrunk log not rewritten"

# 6. New boot: marker gone -> live goes to prev1, prev1 to prev2
rm -f "$OBD_CTL_ROTATED_MARK"
echo "boot3" > "$OBD_CTL_LOG_FILE"
$SH "$CTL" _persist_log
[ "$(cat "$T/usb/bmw-logs/bmw_obd_prev1.log")" = "fresh" ] || fail "prev1 is not the last boot"
[ "$(cat "$T/usb/bmw-logs/bmw_obd_prev2.log")" = "previous boot" ] || fail "prev2 is not the boot before"

# 7. Test seams are ignored without OBD_CTL_TEST=1 (no redirect from a stray environment)
OBD_CTL_TEST=0 OBD_CTL_USB_DIR="$T/elsewhere" $SH "$CTL" _persist_log force >/dev/null 2>&1 || true
[ ! -e "$T/elsewhere" ] || fail "OBD_CTL_USB_DIR honoured without OBD_CTL_TEST"

# 8. No stick: persist is a silent no-op
rm -rf "${T:?}/usb"
$SH "$CTL" _persist_log force || fail "persist without stick must not fail"

# 9. The steering wheel option follows the flag file, and starts nothing when it is missing
export OBD_CTL_WHEEL_FLAG="$T/wheel.on"
export OBD_CTL_VOICE_FLAG="$T/wheel_voice.on"
[ -z "$($SH "$CTL" _wheel_arg)" ] || fail "--wheel without the flag file"
: > "$T/wheel.on"
[ "$($SH "$CTL" _wheel_arg)" = "--wheel" ] || fail "flag file does not give --wheel"
: > "$T/wheel_voice.on"
[ "$($SH "$CTL" _wheel_arg)" = "--wheel-voice" ] || fail "voice flag file does not give --wheel-voice"
[ "$(grep -c -- '--http-port 8765 $(wheel_arg)' "$CTL")" = "2" ] || fail "a daemon start does not pass wheel_arg"

echo "OBD_CTL PERSIST TESTS PASSED ($SH)"
