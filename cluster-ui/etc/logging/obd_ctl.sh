#!/bin/sh
# BMW F10 JLY Cluster — THOR_WiFi + bmw_obd_daemon lifecycle controller (v5.0.3)
# Usage: /etc/logging/obd_ctl.sh {start|stop|status|_persist_log}
#
# Runs ONLY while the LOGGING theme is active.
# Uses JLY's proven STA path on Realtek 8733bs.ko (p2p0 with wlan0 down, as in
# /etc/udhcpc_p2p.sh), with automatic fallback to wlan0 if p2p0 does not associate.
# On stop: cleanly clears DME 0xF300, fsyncs USB CSV, closes TCP 23 and releases
# THOR_WiFi so MHD / xHP / BimmerLink / ISTA on phone/PC have 100% free access.

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

DAEMON="/etc/logging/bmw_obd_daemon"
WPA_CONF="/etc/logging/wpa_thor.conf"
WPA_CTRL="/var/run/wpa_supplicant"
ACTIVE_FLAG="/tmp/bmw_obd_active"
WIFI_PID="/tmp/bmw_obd_wifi.pid"
DAEMON_PID="/tmp/bmw_obd_daemon.pid"
WIFI_STATE="/tmp/bmw_wifi_state"
LOG_FILE="/tmp/bmw_obd.log"
PERSIST_STAMP="/tmp/bmw_obd_persist.stamp"
ROTATED_MARK="/tmp/bmw_obd_persist.rotated"
TEST_USB_DIR=""
WHEEL_FLAG="/etc/logging/wheel.on"
VOICE_FLAG="/etc/logging/wheel_voice.on"
# Test seams, honoured only with OBD_CTL_TEST=1 (never set on the cluster)
if [ "${OBD_CTL_TEST:-0}" = "1" ]; then
    LOG_FILE="${OBD_CTL_LOG_FILE:-$LOG_FILE}"
    PERSIST_STAMP="${OBD_CTL_PERSIST_STAMP:-$PERSIST_STAMP}"
    ROTATED_MARK="${OBD_CTL_ROTATED_MARK:-$ROTATED_MARK}"
    TEST_USB_DIR="${OBD_CTL_USB_DIR:-}"
    WHEEL_FLAG="${OBD_CTL_WHEEL_FLAG:-$WHEEL_FLAG}"
    VOICE_FLAG="${OBD_CTL_VOICE_FLAG:-$VOICE_FLAG}"
fi

log_msg() {
    printf '%s %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo 00:00:00)" "$1" >> "$LOG_FILE"
}

set_wifi_state() {
    printf '%s\n' "$1" > "$WIFI_STATE"
}

has_proc() {
    ps 2>/dev/null | grep -v grep | grep -q "$1"
}

has_iface() {
    grep -q "${1}:" /proc/net/dev 2>/dev/null
}

iface_ip() {
    ifconfig "$1" 2>/dev/null | awk '/inet addr:/{sub(/.*inet addr:/,""); print $1; exit}'
}

wheel_arg() {
    # Thumbwheel read only with wheel.on, voice button too only with wheel_voice.on
    if [ -f "$VOICE_FLAG" ]; then echo "--wheel-voice"
    elif [ -f "$WHEEL_FLAG" ]; then echo "--wheel"; fi
}

find_usb_dir() {
    if [ -n "$TEST_USB_DIR" ]; then
        [ -d "$TEST_USB_DIR" ] && echo "$TEST_USB_DIR"
        return 0
    fi
    awk '$2 ~ /^\/mnt\/usb\// {print $2; exit}' /proc/mounts 2>/dev/null
}

usb_mount_id() {
    # "<device> <mountpoint>" of the USB stick, or NONE: a changed device means the stick re-enumerated
    if [ -n "$TEST_USB_DIR" ]; then
        if [ -d "$TEST_USB_DIR" ]; then echo "test $TEST_USB_DIR"; else echo "NONE"; fi
        return 0
    fi
    id=$(awk '$2 ~ /^\/mnt\/usb\// {print $1, $2; exit}' /proc/mounts 2>/dev/null)
    echo "${id:-NONE}"
}

# Persistent copy of /tmp/bmw_obd.log on the stick (/bmw-logs/bmw_obd_live.log), so the
# reason of a CSV split (daemon restart vs USB re-mount) survives power-off.
# Appends only the new bytes, at most every PERSIST_MIN_SEC unless forced, then sync.
# The first persist of each boot (marker in tmpfs) rotates the previous boot's log.
PERSIST_MIN_SEC=30

rotate_persisted_logs() {
    # Keep the logs of the last 3 boots: bmw_obd_live.log -> bmw_obd_prev1.log -> bmw_obd_prev2.log
    USB_DIR=$(find_usb_dir)
    [ -n "$USB_DIR" ] && [ -d "${USB_DIR}/bmw-logs" ] || return 0
    D="${USB_DIR}/bmw-logs"
    [ -f "$D/bmw_obd_live.log" ] || return 0
    [ -f "$D/bmw_obd_prev1.log" ] && mv -f "$D/bmw_obd_prev1.log" "$D/bmw_obd_prev2.log" 2>/dev/null
    mv -f "$D/bmw_obd_live.log" "$D/bmw_obd_prev1.log" 2>/dev/null || true
}

persist_log_to_usb() {
    force="$1"
    USB_DIR=$(find_usb_dir)
    [ -n "$USB_DIR" ] && [ -d "$USB_DIR" ] || return 0
    [ -f "$LOG_FILE" ] || return 0
    mkdir -p "${USB_DIR}/bmw-logs" 2>/dev/null || return 0
    LIVE="${USB_DIR}/bmw-logs/bmw_obd_live.log"

    first_of_boot=0
    if [ ! -f "$ROTATED_MARK" ]; then
        rotate_persisted_logs
        : > "$ROTATED_MARK"
        rm -f "$PERSIST_STAMP"
        first_of_boot=1
    fi

    size=$(wc -c < "$LOG_FILE" 2>/dev/null | tr -d ' ')
    now=$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)
    last_size=0
    last_t=0
    if [ -f "$PERSIST_STAMP" ] && [ -f "$LIVE" ]; then
        read -r last_size last_t < "$PERSIST_STAMP" 2>/dev/null || true
    fi
    last_size=${last_size:-0}
    last_t=${last_t:-0}
    [ "$size" = "$last_size" ] && return 0
    if [ "$force" != "force" ] && [ "$first_of_boot" -eq 0 ] && [ $((now - last_t)) -lt "$PERSIST_MIN_SEC" ]; then
        return 0
    fi

    # dd only (no head -c / tail -c: optional applets in busybox)
    if [ "$size" -lt "$last_size" ] || [ ! -f "$LIVE" ]; then
        # log restarted or no copy yet: write the whole snapshot via tmp+mv
        TMP_PERSIST="${USB_DIR}/bmw-logs/.bmw_obd_live.tmp"
        if cp "$LOG_FILE" "$TMP_PERSIST" 2>/dev/null && mv -f "$TMP_PERSIST" "$LIVE" 2>/dev/null; then
            size=$(wc -c < "$LIVE" 2>/dev/null | tr -d ' ')
        else
            rm -f "$TMP_PERSIST" 2>/dev/null || true
            return 0
        fi
    else
        # append exactly the bytes last_size+1 .. size (no FAT rewrite of what is already there)
        dd if="$LOG_FILE" bs=1 skip="$last_size" count=$((size - last_size)) 2>/dev/null >> "$LIVE" || return 0
    fi
    sync
    printf '%s %s\n' "$size" "$now" > "$PERSIST_STAMP"
}

write_usb_diag() {
    USB_DIR=$(find_usb_dir)
    [ -n "$USB_DIR" ] && [ -d "$USB_DIR" ] || return 0
    mkdir -p "${USB_DIR}/bmw-logs" 2>/dev/null || return 0
    TMP_DIAG="${USB_DIR}/bmw-logs/.obd_diag.tmp"
    {
        echo "=== BMW OBD DIAG ($(date 2>/dev/null || echo no-date)) ==="
        echo "WIFI_STATE: $(cat "$WIFI_STATE" 2>/dev/null)"
        echo "IFACES: $(cat /proc/net/dev 2>/dev/null | awk -F: 'NR>2{print $1}' | tr '\n' ' ')"
        echo "--- PS ---"
        ps 2>/dev/null | grep -E 'bmw_obd|obd_ctl|wpa_supplicant|hostapd|udhcp' | grep -v grep
        echo "--- IFCONFIG ---"
        ifconfig p2p0 2>/dev/null | head -n 4
        ifconfig wlan0 2>/dev/null | head -n 4
        echo "--- WPA STATUS ---"
        wpa_cli -p "$WPA_CTRL" -i p2p0 status 2>/dev/null | head -n 10
        wpa_cli -p "$WPA_CTRL" -i wlan0 status 2>/dev/null | head -n 10
        echo "--- LAST LOGS ---"
        tail -n 30 "$LOG_FILE" 2>/dev/null
    } > "$TMP_DIAG" 2>/dev/null && mv -f "$TMP_DIAG" "${USB_DIR}/bmw-logs/obd_diag.txt" 2>/dev/null || rm -f "$TMP_DIAG" 2>/dev/null || true
}

stop_daemon_clean() {
    if [ -f "$DAEMON_PID" ]; then
        dpid=$(cat "$DAEMON_PID" 2>/dev/null)
        if [ -n "$dpid" ] && kill -0 "$dpid" 2>/dev/null; then
            kill -TERM "$dpid" 2>/dev/null
            i=0
            while [ "$i" -lt 12 ] && kill -0 "$dpid" 2>/dev/null; do
                usleep 100000 2>/dev/null || sleep 1
                i=$((i + 1))
            done
            kill -KILL "$dpid" 2>/dev/null || true
        fi
        rm -f /tmp/bmw_obd_daemon.pid
    fi
    killall bmw_obd_daemon 2>/dev/null || true
}

stop_wifi_supervisor() {
    if [ -f "$WIFI_PID" ]; then
        wpid=$(cat "$WIFI_PID" 2>/dev/null)
        if [ -n "$wpid" ] && kill -0 "$wpid" 2>/dev/null; then
            kill -TERM "$wpid" 2>/dev/null || true
        fi
        rm -f /tmp/bmw_obd_wifi.pid
    fi
    wpa_cli -p "$WPA_CTRL" -i p2p0 terminate >/dev/null 2>&1 || true
    wpa_cli -p "$WPA_CTRL" -i wlan0 terminate >/dev/null 2>&1 || true
    killall wpa_supplicant 2>/dev/null || true
    killall udhcpc 2>/dev/null || true
    rm -rf /var/run/wpa_supplicant/p2p0 /var/run/wpa_supplicant/wlan0 2>/dev/null || true
    ifconfig p2p0 0.0.0.0 down >/dev/null 2>&1 || true
    set_wifi_state "STOPPED"
}

start_wpa_on_iface() {
    IFACE="$1"
    if [ "$IFACE" = "p2p0" ]; then
        OTHER="wlan0"
    else
        OTHER="p2p0"
    fi

    killall udhcpc_p2p.sh hostapd udhcpd wpa_supplicant udhcpc >/dev/null 2>&1 || true
    rm -f /var/run/hostapd/wlan0
    rm -rf /var/run/wpa_supplicant/p2p0 /var/run/wpa_supplicant/wlan0 2>/dev/null || true
    mkdir -p "$WPA_CTRL"

    ifconfig "$OTHER" 0.0.0.0 down >/dev/null 2>&1 || true
    ifconfig "$IFACE" 0.0.0.0 up >/dev/null 2>&1 || true
    usleep 200000 2>/dev/null || sleep 1

    log_msg "starting wpa_supplicant on $IFACE"
    set_wifi_state "${IFACE}:START"
    if ! wpa_supplicant -B -Dnl80211 -i "$IFACE" -c "$WPA_CONF" >> "$LOG_FILE" 2>&1; then
        log_msg "nl80211 failed on $IFACE, trying wext"
        wpa_supplicant -B -Dwext -i "$IFACE" -c "$WPA_CONF" >> "$LOG_FILE" 2>&1 || true
    fi
}

ensure_thor_ip() {
    IFACE="$1"
    ip=$(iface_ip "$IFACE")
    case "$ip" in
        192.168.4.*)
            set_wifi_state "${IFACE}:OK:${ip}"
            return 0
            ;;
    esac

    log_msg "THOR_WiFi associated on $IFACE, requesting DHCP..."
    set_wifi_state "${IFACE}:DHCP"
    udhcpc -i "$IFACE" -n -q -t 3 -T 2 >/dev/null 2>&1 || true
    ip=$(iface_ip "$IFACE")
    case "$ip" in
        192.168.4.*)
            log_msg "DHCP IP on $IFACE: $ip"
            set_wifi_state "${IFACE}:OK:${ip}"
            return 0
            ;;
    esac

    log_msg "DHCP timeout on $IFACE, setting static 192.168.4.20/24"
    ifconfig "$IFACE" 192.168.4.20 netmask 255.255.255.0 up >/dev/null 2>&1 || true
    route add -net 192.168.4.0 netmask 255.255.255.0 dev "$IFACE" >/dev/null 2>&1 || true
    ip=$(iface_ip "$IFACE")
    set_wifi_state "${IFACE}:STATIC:${ip:-192.168.4.20}"
}

wifi_supervisor_loop() {
    echo $$ > "$WIFI_PID"
    log_msg "wifi supervisor started (pid=$$)"
    set_wifi_state "WAIT_DRV"

    # Wait up to 20s for 8733bs.ko / wlan0/p2p0 from net_setup.sh
    tries=0
    while [ -f "$ACTIVE_FLAG" ] && [ "$tries" -lt 20 ]; do
        if has_iface p2p0 || has_iface wlan0; then
            break
        fi
        sleep 1
        tries=$((tries + 1))
    done

    if [ ! -f "$ACTIVE_FLAG" ]; then
        rm -f /tmp/bmw_obd_wifi.pid
        exit 0
    fi

    if ! has_iface p2p0 && ! has_iface wlan0; then
        log_msg "wlan0/p2p0 missing, loading 8733bs.ko"
        insmod /lib/modules/4.9.170/8733bs.ko ifname=wlan0 if2name=p2p0 rtw_channel_plan=0x06 >> "$LOG_FILE" 2>&1 || true
        sleep 2
    fi

    # Prefer p2p0 first (matches JLY's own /etc/udhcpc_p2p.sh on 8733bs.ko), fallback to wlan0
    if has_iface p2p0; then
        CUR_IF="p2p0"
    else
        CUR_IF="wlan0"
    fi

    start_wpa_on_iface "$CUR_IF"
    fail_ticks=0
    last_st=""
    last_usb=$(usb_mount_id)
    log_msg "usb mount: $last_usb"
    persist_log_to_usb force
    hb_ticks=0

    while [ -f "$ACTIVE_FLAG" ]; do
        # USB stick re-enumeration / unmount is one of the two causes of a CSV split
        cur_usb=$(usb_mount_id)
        if [ "$cur_usb" != "$last_usb" ]; then
            log_msg "usb mount changed: $last_usb -> $cur_usb"
            last_usb="$cur_usb"
            persist_log_to_usb force
        fi

        # Heartbeat every ~60s (20 ticks x 3s): proves the supervisor and the daemon were alive
        hb_ticks=$((hb_ticks + 1))
        if [ "$hb_ticks" -ge 20 ]; then
            hb_ticks=0
            log_msg "heartbeat daemon=$(cat "$DAEMON_PID" 2>/dev/null || echo none) wifi=$(cat "$WIFI_STATE" 2>/dev/null) usb=$cur_usb"
        fi

        # Ensure stock hostapd did not reclaim wlan0
        if has_proc hostapd; then
            log_msg "hostapd reappeared, reclaiming $CUR_IF for THOR_WiFi"
            start_wpa_on_iface "$CUR_IF"
            fail_ticks=0
        fi

        st=$(wpa_cli -p "$WPA_CTRL" -i "$CUR_IF" status 2>/dev/null | awk -F= '/^wpa_state=/{print $2; exit}')
        if [ "$st" = "COMPLETED" ]; then
            fail_ticks=0
            ensure_thor_ip "$CUR_IF"
        else
            fail_ticks=$((fail_ticks + 1))
            if [ -z "$st" ]; then
                set_wifi_state "${CUR_IF}:NO_WPA"
            else
                set_wifi_state "${CUR_IF}:${st}"
            fi

            # After ~15s (5 ticks x 3s) without association, flip between p2p0 and wlan0
            if [ "$fail_ticks" -ge 5 ]; then
                if [ "$CUR_IF" = "p2p0" ] && has_iface wlan0; then
                    CUR_IF="wlan0"
                elif [ "$CUR_IF" = "wlan0" ] && has_iface p2p0; then
                    CUR_IF="p2p0"
                fi
                log_msg "retrying THOR_WiFi on $CUR_IF (prev state=${st:-empty})"
                start_wpa_on_iface "$CUR_IF"
                fail_ticks=0
            fi
        fi

        # Keep daemon alive (and restart if replaced on disk by an update) while LOGGING is active
        if [ -f "$DAEMON_PID" ]; then
            dpid=$(cat "$DAEMON_PID" 2>/dev/null)
            need_restart=0
            if [ -z "$dpid" ] || ! kill -0 "$dpid" 2>/dev/null; then
                need_restart=1
            else
                exe_path=$(readlink "/proc/$dpid/exe" 2>/dev/null || echo "")
                case "$exe_path" in
                    "$DAEMON") ;;
                    *) need_restart=1 ;;
                esac
            fi
            if [ "$need_restart" -eq 1 ]; then
                log_msg "restarting bmw_obd_daemon (stale or dead pid=${dpid:-none})"
                stop_daemon_clean
                "$DAEMON" -v --host 192.168.4.1 --port 23 --http-port 8765 $(wheel_arg) </dev/null >> "$LOG_FILE" 2>&1 &
                echo $! > "$DAEMON_PID"
                persist_log_to_usb force
            fi
        fi

        persist_log_to_usb

        # Write diagnostic snapshot to USB ONLY on Wi-Fi state change (no periodic FAT churn)
        cur_ws=$(cat "$WIFI_STATE" 2>/dev/null)
        if [ "$cur_ws" != "$last_st" ]; then
            last_st="$cur_ws"
            write_usb_diag
        fi

        sleep 3
    done

    rm -f /tmp/bmw_obd_wifi.pid
    exit 0
}

case "$1" in
    start)
        log_msg "obd_ctl start invoked"
        touch "$ACTIVE_FLAG"
        # Start OBD/HTTP/USB daemon immediately so 127.0.0.1:8765 answers in <50ms
        need_start=1
        if [ -f "$DAEMON_PID" ]; then
            dpid=$(cat "$DAEMON_PID" 2>/dev/null)
            if [ -n "$dpid" ] && kill -0 "$dpid" 2>/dev/null; then
                exe_path=$(readlink "/proc/$dpid/exe" 2>/dev/null || echo "")
                case "$exe_path" in
                    "$DAEMON")
                        need_start=0
                        ;;
                    *)
                        log_msg "stale/updated bmw_obd_daemon (pid=$dpid exe=$exe_path), restarting"
                        stop_daemon_clean
                        need_start=1
                        ;;
                esac
            fi
        fi
        if [ "$need_start" -eq 1 ]; then
            if [ -x "$DAEMON" ]; then
                "$DAEMON" -v --host 192.168.4.1 --port 23 --http-port 8765 $(wheel_arg) </dev/null >> "$LOG_FILE" 2>&1 &
                echo $! > "$DAEMON_PID"
                log_msg "bmw_obd_daemon started (pid=$!)"
            else
                log_msg "ERR: $DAEMON missing or not executable"
                set_wifi_state "ERR_NO_BIN"
            fi
        fi
        # Start Wi-Fi supervisor if not already running
        need_wifi=1
        if [ -f "$WIFI_PID" ]; then
            wpid=$(cat "$WIFI_PID" 2>/dev/null)
            if [ -n "$wpid" ] && kill -0 "$wpid" 2>/dev/null; then
                need_wifi=0
            fi
        fi
        if [ "$need_wifi" -eq 1 ]; then
            "$0" _wifi_loop </dev/null >> "$LOG_FILE" 2>&1 &
        fi
        ;;
    _wifi_loop)
        wifi_supervisor_loop
        ;;
    stop)
        log_msg "obd_ctl stop invoked"
        rm -f /tmp/bmw_obd_active
        stop_daemon_clean
        stop_wifi_supervisor
        log_msg "bmw_obd stopped cleanly (THOR_WiFi released)"
        write_usb_diag
        persist_log_to_usb force
        sync
        ;;
    _wheel_arg)
        # test: the option given to the daemon
        wheel_arg
        ;;
    _persist_log)
        # manual / test: copy /tmp/bmw_obd.log to <usb>/bmw-logs/bmw_obd_live.log now
        persist_log_to_usb "${2:-force}"
        ;;
    status)
        if [ -f "$DAEMON_PID" ] && kill -0 "$(cat "$DAEMON_PID" 2>/dev/null)" 2>/dev/null; then
            echo "RUNNING ($(cat "$WIFI_STATE" 2>/dev/null))"
        else
            echo "STOPPED"
        fi
        ;;
    *)
        echo "Usage: $0 {start|stop|status|_persist_log}"
        exit 1
        ;;
esac
exit 0
