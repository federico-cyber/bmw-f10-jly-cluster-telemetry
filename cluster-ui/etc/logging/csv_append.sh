#!/bin/sh
# BMW F10 JLY Cluster - Safe non-blocking CSV telemetry appender
# Arg 1: session filename stem (alphanumeric + underscore only)
# Arg 2: semicolon-separated CSV rows

SESSION="$1"
ROWS="$2"

[ -n "$SESSION" ] && [ -n "$ROWS" ] || exit 0

# Find first real mounted USB storage under /mnt/usb/
USB_DIR=$(awk '$2 ~ /^\/mnt\/usb\// {print $2; exit}' /proc/mounts)
[ -n "$USB_DIR" ] && [ -d "$USB_DIR" ] || exit 0

LOG_DIR="${USB_DIR}/bmw-logs"
mkdir -p "$LOG_DIR" 2>/dev/null || exit 0

OUT="${LOG_DIR}/${SESSION}.csv"
if [ ! -f "$OUT" ]; then
    printf '%s\n' "ts_ms,rtc,rpm,speed_kmh,gear,drive_mode,oil_temp_c,water_temp_c,batt_v,lpk,fuel_pct,fuel_main_l,fuel_sub_l,dte_km,out_temp_c,eng_oil_pct,turbo_psi,turbo_bar,boost_pct,oil_press_pct,gearbox_temp_c,diff_oil_temp_c,gx,gy,gz,steer_deg,tpms_fl_kpa,tpms_fr_kpa,tpms_rl_kpa,tpms_rr_kpa,odo_km,trip_a_km" > "$OUT" 2>/dev/null || exit 0
fi

printf '%s\n' "$ROWS" | tr ';' '\n' >> "$OUT" 2>/dev/null || exit 0

# Periodic sync (~every 5 flushes = ~10s) to protect data on sudden power-off
CNT_FILE="/tmp/jly_log_sync_cnt"
CNT=0
[ -f "$CNT_FILE" ] && CNT=$(cat "$CNT_FILE" 2>/dev/null)
case "$CNT" in
    ''|*[!0-9]*) CNT=0 ;;
esac
CNT=$((CNT + 1))
if [ "$CNT" -ge 5 ]; then
    echo 0 > "$CNT_FILE"
    sync
else
    echo "$CNT" > "$CNT_FILE"
fi
exit 0
