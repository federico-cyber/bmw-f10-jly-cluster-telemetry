#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$DIR/.." && pwd)"
EXPLICIT_CROSS_CC="${CROSS_CC:-}"
CC="${EXPLICIT_CROSS_CC:-aarch64-linux-musl-gcc}"
OBJDUMP="${CROSS_OBJDUMP:-aarch64-linux-musl-objdump}"
OUT="$DIR/shift_play_aarch64"
WAV_BEEP="$ROOT_DIR/cluster-ui/assets/shift_beep.wav"

TMP=$(mktemp -d /tmp/shift_play_build.XXXXXX)
trap 'rm -rf "${TMP:?}"' EXIT

echo "=== 1. Host x86_64 unit test with mock libasound ==="
cat > "$TMP/mock_asound.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct _snd_pcm { char dev[64]; unsigned int ch; unsigned int rate; unsigned long buf; unsigned long frames_written; } snd_pcm_t;
typedef struct _snd_pcm_hw_params { int dummy[16]; } snd_pcm_hw_params_t;

int snd_pcm_open(snd_pcm_t **pcm, const char *name, int stream, int mode) {
    if (stream != 0 || mode != 0) return -22;
    if (strcmp(name, "fail_dev") == 0) return -16;
    snd_pcm_t *p = calloc(1, sizeof(*p));
    snprintf(p->dev, sizeof(p->dev), "%s", name);
    *pcm = p;
    return 0;
}
size_t snd_pcm_hw_params_sizeof(void) { return sizeof(snd_pcm_hw_params_t); }
int snd_pcm_hw_params_any(snd_pcm_t *pcm, snd_pcm_hw_params_t *hw) { return (pcm && hw) ? 0 : -22; }
int snd_pcm_hw_params_set_access(snd_pcm_t *pcm, snd_pcm_hw_params_t *hw, int a) { (void)pcm; (void)hw; return a == 3 ? 0 : -22; }
int snd_pcm_hw_params_set_format(snd_pcm_t *pcm, snd_pcm_hw_params_t *hw, int f) { (void)pcm; (void)hw; return f == 2 ? 0 : -22; }
int snd_pcm_hw_params_set_channels(snd_pcm_t *pcm, snd_pcm_hw_params_t *hw, unsigned int c) { (void)hw; pcm->ch = c; return 0; }
int snd_pcm_hw_params_set_rate_near(snd_pcm_t *pcm, snd_pcm_hw_params_t *hw, unsigned int *r, int *d) { (void)hw; (void)d; pcm->rate = *r; return 0; }
int snd_pcm_hw_params_set_buffer_size_near(snd_pcm_t *pcm, snd_pcm_hw_params_t *hw, unsigned long *b) { (void)hw; pcm->buf = *b; return 0; }
int snd_pcm_hw_params(snd_pcm_t *pcm, snd_pcm_hw_params_t *hw) { return (pcm && hw) ? 0 : -22; }
int snd_pcm_prepare(snd_pcm_t *pcm) { return pcm ? 0 : -22; }
long snd_pcm_writei(snd_pcm_t *pcm, const void *buf, unsigned long frames) {
    (void)buf;
    if (!pcm) return -22;
    /* Simulate one underrun on first write to test snd_pcm_prepare recovery */
    static int injected = 0;
    if (!injected) { injected = 1; return -32; }
    pcm->frames_written += frames;
    return (long)frames;
}
int snd_pcm_drain(snd_pcm_t *pcm) { return pcm ? 0 : -22; }
int snd_pcm_close(snd_pcm_t *pcm) { free(pcm); return 0; }
const char *snd_strerror(int e) { return e == -16 ? "Device or resource busy" : (e == -32 ? "Broken pipe" : "err"); }
EOF

gcc -O2 -Wall -Wextra -Werror -DSHIFT_PLAY_HOST_TEST "$DIR/shift_play.c" "$TMP/mock_asound.c" -o "$TMP/shift_play_x86"
"$TMP/shift_play_x86" plug:softvol-music "$WAV_BEEP"

set +e
"$TMP/shift_play_x86" fail_dev "$WAV_BEEP"
rc_fail_dev=$?
"$TMP/shift_play_x86" plug:softvol-music /nonexistent.wav
rc_no_wav=$?
set -e

if [ "$rc_fail_dev" -ne 4 ]; then
    echo "ERROR: fail_dev expected exit code 4, got $rc_fail_dev" >&2
    exit 1
fi
if [ "$rc_no_wav" -ne 1 ]; then
    echo "ERROR: nonexistent wav expected exit code 1, got $rc_no_wav" >&2
    exit 1
fi
echo "Host x86_64 mock-ALSA tests PASSED!"

if ! command -v "$CC" >/dev/null 2>&1; then
    if [ -n "$EXPLICIT_CROSS_CC" ]; then
        echo "ERROR: Explicitly configured CROSS_CC='$EXPLICIT_CROSS_CC' not found or not executable." >&2
        exit 1
    fi
    echo "=== 2. Skipping ARM64 cross-compile ($CC not found in PATH) ==="
    echo "To build aarch64 binary: CROSS_CC=/path/to/aarch64-linux-musl-gcc bash $0"
    exit 0
fi

echo "=== 2. Build link-time ARM64 stubs (libasound.so.2 unversioned + libc.so.6 GLIBC_2.17) ==="
cat > "$TMP/stub_asound.c" <<'EOF'
void snd_pcm_open(void) {}
void snd_pcm_hw_params_sizeof(void) {}
void snd_pcm_hw_params_any(void) {}
void snd_pcm_hw_params_set_access(void) {}
void snd_pcm_hw_params_set_format(void) {}
void snd_pcm_hw_params_set_channels(void) {}
void snd_pcm_hw_params_set_rate_near(void) {}
void snd_pcm_hw_params_set_buffer_size_near(void) {}
void snd_pcm_hw_params(void) {}
void snd_pcm_prepare(void) {}
void snd_pcm_writei(void) {}
void snd_pcm_drain(void) {}
void snd_pcm_close(void) {}
void snd_strerror(void) {}
EOF

cat > "$TMP/stub_libc.c" <<'EOF'
void __libc_start_main(void) {}
void abort(void) {}
void open(void) {}
void read(void) {}
void close(void) {}
void malloc(void) {}
void free(void) {}
void memset(void) {}
void printf(void) {}
EOF

cat > "$TMP/libc.ver" <<'EOF'
GLIBC_2.17 {
    global:
        __libc_start_main;
        abort;
        open;
        read;
        close;
        malloc;
        free;
        memset;
        printf;
    local:
        *;
};
EOF

"$CC" -shared -fPIC -nostdlib -Wl,-soname,libasound.so.2 "$TMP/stub_asound.c" -o "$TMP/libasound.so.2"
ln -sf libasound.so.2 "$TMP/libasound.so"
"$CC" -shared -fPIC -nostdlib -Wl,-soname,libc.so.6 -Wl,--version-script="$TMP/libc.ver" "$TMP/stub_libc.c" -o "$TMP/libc.so.6"
ln -sf libc.so.6 "$TMP/libc.so"

echo "=== 3. Build aarch64 glibc-ABI CRT _start + shift_play ==="
cat > "$TMP/crt_start.S" <<'EOF'
.text
.global _start
.type _start, %function
_start:
    mov x29, #0
    mov x30, #0
    mov x5, x0              /* rtld_fini */
    ldr x1, [sp]            /* argc */
    add x2, sp, #8          /* argv */
    mov x6, sp              /* stack_end */
    adrp x0, main
    add x0, x0, :lo12:main  /* main */
    mov x3, #0              /* init = NULL */
    mov x4, #0              /* fini = NULL */
    bl __libc_start_main
    bl abort
.size _start, . - _start
EOF

"$CC" -O2 -Wall -Wextra -Werror -fno-stack-protector -fno-builtin -fno-PIE \
    -c "$DIR/shift_play.c" -o "$TMP/shift_play.o"
"$CC" -c "$TMP/crt_start.S" -o "$TMP/crt_start.o"
"$CC" -nostdlib -no-pie \
    -Wl,--dynamic-linker=/lib/ld-linux-aarch64.so.1 \
    -Wl,--no-as-needed \
    -L"$TMP" "$TMP/crt_start.o" "$TMP/shift_play.o" -lasound -lc \
    -o "$OUT"
chmod 0755 "$OUT"

echo "=== 4. Verify ARM64 ELF headers, interp, NEEDED, VERNEED, UND symbols ==="
file "$OUT" | grep -q "ARM aarch64"
readelf -l "$OUT" | grep -q "/lib/ld-linux-aarch64.so.1"
needed_out=$(readelf -d "$OUT")
printf '%s\n' "$needed_out" | grep -q "Shared library: \[libasound.so.2\]"
printf '%s\n' "$needed_out" | grep -q "Shared library: \[libc.so.6\]"
if printf '%s\n' "$needed_out" | grep -qE "RPATH|RUNPATH"; then
    echo "ERROR: Unexpected RPATH/RUNPATH in $OUT" >&2
    exit 1
fi
readelf -V "$OUT" | grep -q "Name: GLIBC_2.17"
readelf -sW "$OUT" | grep " UND "
if command -v "$OBJDUMP" >/dev/null 2>&1; then
    "$OBJDUMP" -d --disassemble=_start "$OUT" >/dev/null
fi
echo "ARM64 ELF verification PASSED: $(ls -lh "$OUT")"
