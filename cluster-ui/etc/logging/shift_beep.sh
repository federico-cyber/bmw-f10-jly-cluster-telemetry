#!/bin/sh
# Shift beep for LOGGING (v4.7). Never blocks the VehicleEvent shell thread:
# the player runs in background and the script returns at once.
#   shift_beep.sh play   -> plays /etc/logging/shift_beep.wav via native libasound.so.2
#                           player (/etc/logging/shift_play on plug:softvol-music, matching
#                           libVehicleEvent.so AlarmSound), with aplay/tinyplay fallbacks.
#   shift_beep.sh probe  -> writes cluster audio facts to <usb>/bmw-logs/audio_probe.txt
# Same PATH as obd_ctl.sh: the Launcher shell may start us with a minimal PATH.
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

WAV=/etc/logging/shift_beep.wav
PLAY=/etc/logging/shift_play
LOG=/tmp/shift_beep.log

now() { date '+%H:%M:%S' 2>/dev/null || echo 00:00:00; }

find_bin() {
    for d in $(echo "$PATH" | tr ':' ' '); do
        [ -x "$d/$1" ] && { echo "$d/$1"; return 0; }
    done
    return 1
}

usb_dir() {
    for d in /mnt/usb/*; do
        [ -d "$d" ] && grep -q " $d " /proc/mounts 2>/dev/null && { echo "$d"; return 0; }
    done
    return 1
}

play_once() {
    # 1) Primary: native ALSA libasound.so.2 player (same PCM device as AlarmSound)
    if [ -x "$PLAY" ]; then
        for dev in plug:softvol-music plug:softvol-system default; do
            "$PLAY" "$dev" "$WAV" >> "$LOG" 2>&1
            rc=$?
            echo "$(now) shift_play($dev) exit=$rc" >> "$LOG"
            [ "$rc" -eq 0 ] && return 0
        done
    fi

    # 2) Fallback: aplay with explicit dmix/softvol device, then default
    A=$(find_bin aplay) || A=""
    if [ -n "$A" ]; then
        for dev in plug:softvol-music plug:softvol-system; do
            "$A" -D "$dev" -q "$WAV" >> "$LOG" 2>&1
            rc=$?
            echo "$(now) aplay($dev) exit=$rc" >> "$LOG"
            [ "$rc" -eq 0 ] && return 0
        done
        "$A" -q "$WAV" >> "$LOG" 2>&1
        rc=$?
        echo "$(now) aplay(default) exit=$rc" >> "$LOG"
        [ "$rc" -eq 0 ] && return 0
    fi

    # 3) Last resort: tinyplay
    T=$(find_bin tinyplay) || T=""
    if [ -n "$T" ]; then
        "$T" "$WAV" >> "$LOG" 2>&1
        rc=$?
        echo "$(now) tinyplay exit=$rc" >> "$LOG"
        [ "$rc" -eq 0 ] && return 0
    fi

    echo "$(now) all audio backends failed" >> "$LOG"
    return 1
}

echo "$(now) invoked: $1" >> "$LOG"

case "$1" in
    play)
        ( play_once ) </dev/null >/dev/null 2>&1 &
        ;;
    probe)
        U=$(usb_dir) || exit 0
        mkdir -p "$U/bmw-logs" 2>/dev/null || exit 0
        {
            echo "=== AUDIO PROBE v4.7 ($(date 2>/dev/null)) ==="
            echo "PATH=$PATH"
            echo "--- shift_play & libasound ---"
            ls -la "$PLAY" "$WAV" /usr/lib/libasound* /lib/libasound* 2>/dev/null
            for b in aplay amixer tinyplay tinymix tinypcminfo speaker-test; do
                echo "$b: $(find_bin "$b" || echo -)"
            done
            echo "--- /etc/asound.conf ---"; cat /etc/asound.conf 2>/dev/null
            echo "--- /proc/asound/cards ---"; cat /proc/asound/cards 2>/dev/null
            echo "--- /proc/asound/pcm ---"; cat /proc/asound/pcm 2>/dev/null
            echo "--- /dev/snd ---"; ls -l /dev/snd 2>/dev/null
            echo "--- open snd handles ---"; ls -l /proc/[0-9]*/fd 2>/dev/null | grep snd | head -n 10
            echo "--- shift_beep.log ---"; tail -n 40 "$LOG" 2>/dev/null
            echo "--- Launcher.log (LoggingBootstrap) ---"
            grep -E "LoggingBootstrap|shift_beep" /tmp/Launcher.log 2>/dev/null | tail -n 30
        } > "$U/bmw-logs/audio_probe.txt" 2>&1
        ;;
esac
exit 0
