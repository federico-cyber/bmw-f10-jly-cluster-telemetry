#!/bin/sh
# BMW F10 JLY Cluster — Maintenance USB import/export helper (v4.9)
# Usage:
#   /etc/logging/maint_usb.sh stage
#   /etc/logging/maint_usb.sh export '<json>'

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

LOCAL_BAK="/etc/logging/manutenzioni.json"
STAGE_FILE="/tmp/maint_usb_import.json"
STATUS_FILE="/tmp/maint_usb_status"

find_usb() {
    awk '$2 ~ /^\/mnt\/usb\// {print $2; exit}' /proc/mounts 2>/dev/null
}

write_status() {
    printf '%s\n' "$1" > "${STATUS_FILE}.tmp" 2>/dev/null && mv -f "${STATUS_FILE}.tmp" "$STATUS_FILE" 2>/dev/null || true
}

case "$1" in
    stage)
        USB_DIR=$(find_usb)
        SRC=""
        if [ -n "$USB_DIR" ] && [ -d "$USB_DIR" ]; then
            if [ -f "${USB_DIR}/bmw-logs/manutenzioni.json" ]; then
                SRC="${USB_DIR}/bmw-logs/manutenzioni.json"
            elif [ -f "${USB_DIR}/manutenzioni.json" ]; then
                SRC="${USB_DIR}/manutenzioni.json"
            fi
        fi

        if [ -n "$SRC" ] && [ -s "$SRC" ]; then
            if cp -f "$SRC" "${STAGE_FILE}.tmp" 2>/dev/null && mv -f "${STAGE_FILE}.tmp" "$STAGE_FILE" 2>/dev/null; then
                write_status "OK:${SRC}"
            else
                rm -f "${STAGE_FILE}.tmp" "$STAGE_FILE" 2>/dev/null || true
                write_status "ERR_COPY"
            fi
        else
            rm -f "$STAGE_FILE" "${STAGE_FILE}.tmp" 2>/dev/null || true
            if [ -n "$USB_DIR" ] && [ -d "$USB_DIR" ]; then
                write_status "NO_FILE"
            else
                write_status "NO_USB"
            fi
        fi
        ;;

    export)
        JSON_DATA="$2"
        if [ -z "$JSON_DATA" ] && [ -s "/tmp/maint_export.json" ]; then
            JSON_DATA=$(cat "/tmp/maint_export.json" 2>/dev/null)
        fi
        if [ -z "$JSON_DATA" ]; then
            write_status "ERR_EMPTY"
            exit 0
        fi

        if printf '%s\n' "$JSON_DATA" > "${LOCAL_BAK}.tmp" 2>/dev/null; then
            mv -f "${LOCAL_BAK}.tmp" "$LOCAL_BAK" 2>/dev/null || rm -f "${LOCAL_BAK}.tmp" 2>/dev/null || true
        fi

        USB_DIR=$(find_usb)
        if [ -n "$USB_DIR" ] && [ -d "$USB_DIR" ]; then
            mkdir -p "${USB_DIR}/bmw-logs" 2>/dev/null || true
            USB_OUT="${USB_DIR}/bmw-logs/manutenzioni.json"
            USB_TMP="${USB_DIR}/bmw-logs/.manutenzioni.tmp"
            if printf '%s\n' "$JSON_DATA" > "$USB_TMP" 2>/dev/null && mv -f "$USB_TMP" "$USB_OUT" 2>/dev/null; then
                write_status "OK_USB"
            else
                rm -f "$USB_TMP" 2>/dev/null || true
                write_status "OK_LOCAL"
            fi
        else
            write_status "OK_LOCAL"
        fi
        ;;

    *)
        echo "Usage: $0 {stage|export [json]}"
        exit 1
        ;;
esac
exit 0
