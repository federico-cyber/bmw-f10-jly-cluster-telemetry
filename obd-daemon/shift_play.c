/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
 *
 * shift_play.c — Minimal ALSA WAV player for the BMW F10 JLY cluster (ARM64).
 *
 * Mirrors AlarmSound::open_pcm() and AlarmSound::playback() in the cluster's
 * native libVehicleEvent.so: opens "plug:softvol-music" (dmix + softvol) via
 * libasound.so.2 with S16_LE, RW_INTERLEAVED, 2ch, 48000 Hz, buffer 4096 frames.
 *
 * Usage: shift_play <pcm_device> <wav_path>
 *   e.g. shift_play plug:softvol-music /etc/logging/shift_beep.wav
 *
 * Zero CLI dependencies (works even when aplay/tinyplay are absent).
 * Built either natively on x86_64 (for unit testing with a mock libasound)
 * or cross-compiled for aarch64 against GLIBC_2.17 + unversioned libasound.so.2.
 */

#include <stdint.h>
#include <stddef.h>

#ifdef SHIFT_PLAY_HOST_TEST
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#else
/* Declare only symbols verified as @GLIBC_2.17 in /usr/bin/Launcher and /usr/bin/splash */
extern int open(const char *pathname, int flags, ...);
extern long read(int fd, void *buf, size_t count);
extern int close(int fd);
extern void *malloc(size_t size);
extern void free(void *ptr);
extern void *memset(void *s, int c, size_t n);
extern int printf(const char *fmt, ...);
#define O_RDONLY 0
#endif

/* ALSA libasound.so.2 symbols (unversioned, verified in libVehicleEvent.so) */
typedef struct _snd_pcm snd_pcm_t;
typedef struct _snd_pcm_hw_params snd_pcm_hw_params_t;

#define SND_PCM_STREAM_PLAYBACK      0
#define SND_PCM_ACCESS_RW_INTERLEAVED 3
#define SND_PCM_FORMAT_S16_LE        2

extern int snd_pcm_open(snd_pcm_t **pcm, const char *name, int stream, int mode);
extern size_t snd_pcm_hw_params_sizeof(void);
extern int snd_pcm_hw_params_any(snd_pcm_t *pcm, snd_pcm_hw_params_t *params);
extern int snd_pcm_hw_params_set_access(snd_pcm_t *pcm, snd_pcm_hw_params_t *params, int access);
extern int snd_pcm_hw_params_set_format(snd_pcm_t *pcm, snd_pcm_hw_params_t *params, int format);
extern int snd_pcm_hw_params_set_channels(snd_pcm_t *pcm, snd_pcm_hw_params_t *params, unsigned int val);
extern int snd_pcm_hw_params_set_rate_near(snd_pcm_t *pcm, snd_pcm_hw_params_t *params, unsigned int *val, int *dir);
extern int snd_pcm_hw_params_set_buffer_size_near(snd_pcm_t *pcm, snd_pcm_hw_params_t *params, unsigned long *val);
extern int snd_pcm_hw_params(snd_pcm_t *pcm, snd_pcm_hw_params_t *params);
extern int snd_pcm_prepare(snd_pcm_t *pcm);
extern long snd_pcm_writei(snd_pcm_t *pcm, const void *buffer, unsigned long size);
extern int snd_pcm_drain(snd_pcm_t *pcm);
extern int snd_pcm_close(snd_pcm_t *pcm);
extern const char *snd_strerror(int errnum);

static uint16_t rd_u16(const uint8_t *p) {
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t rd_u32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static int tag_eq(const uint8_t *p, char a, char b, char c, char d) {
    return p[0] == (uint8_t)a && p[1] == (uint8_t)b && p[2] == (uint8_t)c && p[3] == (uint8_t)d;
}

static int parse_wav(const uint8_t *buf, size_t len,
                     unsigned int *out_ch, unsigned int *out_rate, unsigned int *out_bits,
                     size_t *out_data_off, size_t *out_data_len) {
    *out_ch = 2;
    *out_rate = 48000;
    *out_bits = 16;
    *out_data_off = 44;
    *out_data_len = (len > 44) ? (len - 44) : 0;

    if (len < 44 || !tag_eq(buf, 'R', 'I', 'F', 'F') || !tag_eq(buf + 8, 'W', 'A', 'V', 'E')) {
        return -1;
    }

    size_t pos = 12;
    int got_fmt = 0, got_data = 0;
    while (pos + 8 <= len) {
        const uint8_t *chdr = buf + pos;
        uint32_t csize = rd_u32(chdr + 4);
        size_t payload = pos + 8;
        if (payload > len) break;
        size_t avail = len - payload;
        size_t clen = (csize <= avail) ? (size_t)csize : avail;

        if (tag_eq(chdr, 'f', 'm', 't', ' ') && clen >= 16) {
            uint16_t audio_fmt = rd_u16(buf + payload + 0);
            uint16_t nch = rd_u16(buf + payload + 2);
            uint32_t sr = rd_u32(buf + payload + 4);
            uint16_t bps = rd_u16(buf + payload + 14);
            if (audio_fmt != 1 || bps != 16 || (nch != 1 && nch != 2) || sr < 8000 || sr > 96000) {
                return -2;
            }
            *out_ch = nch;
            *out_rate = sr;
            *out_bits = bps;
            got_fmt = 1;
        } else if (tag_eq(chdr, 'd', 'a', 't', 'a')) {
            *out_data_off = payload;
            *out_data_len = clen;
            got_data = 1;
            break;
        }

        size_t step = 8 + (size_t)csize + ((size_t)csize & 1u);
        if (step <= 8 || pos + step <= pos) break;
        pos += step;
    }

    return (got_fmt && got_data && *out_data_len > 0) ? 0 : -3;
}

int main(int argc, char **argv) {
    const char *dev = (argc >= 2 && argv[1][0] != '\0') ? argv[1] : "plug:softvol-music";
    const char *wav_path = (argc >= 3 && argv[2][0] != '\0') ? argv[2] : "/etc/logging/shift_beep.wav";

    int fd = open(wav_path, O_RDONLY);
    if (fd < 0) {
        printf("shift_play: open failed: %s\n", wav_path);
        return 1;
    }

    /* Cap WAV buffer at 2 MB (shift_beep.wav is ~40 KB, stock ding.wav is ~230 KB) */
    const size_t max_wav = 2u * 1024u * 1024u;
    uint8_t *wav = (uint8_t *)malloc(max_wav);
    if (!wav) {
        close(fd);
        printf("shift_play: oom\n");
        return 2;
    }

    size_t total = 0;
    while (total < max_wav) {
        long n = read(fd, wav + total, max_wav - total);
        if (n <= 0) break;
        total += (size_t)n;
    }
    close(fd);

    unsigned int channels = 2, rate = 48000, bits = 16;
    size_t data_off = 0, data_len = 0;
    int prc = parse_wav(wav, total, &channels, &rate, &bits, &data_off, &data_len);
    if (prc != 0) {
        printf("shift_play: bad wav (%d) size=%lu path=%s\n", prc, (unsigned long)total, wav_path);
        free(wav);
        return 3;
    }

    snd_pcm_t *pcm = NULL;
    int rc = snd_pcm_open(&pcm, dev, SND_PCM_STREAM_PLAYBACK, 0);
    if (rc < 0 || !pcm) {
        printf("shift_play: snd_pcm_open(%s) failed: %d (%s)\n", dev, rc, snd_strerror(rc));
        free(wav);
        return 4;
    }

    size_t hw_sz = snd_pcm_hw_params_sizeof();
    snd_pcm_hw_params_t *hw = (snd_pcm_hw_params_t *)malloc(hw_sz);
    if (!hw) {
        snd_pcm_close(pcm);
        free(wav);
        printf("shift_play: hw oom\n");
        return 5;
    }
    memset(hw, 0, hw_sz);

    if ((rc = snd_pcm_hw_params_any(pcm, hw)) < 0) {
        printf("shift_play: hw_params_any failed: %d (%s)\n", rc, snd_strerror(rc));
        goto fail_pcm;
    }
    if ((rc = snd_pcm_hw_params_set_access(pcm, hw, SND_PCM_ACCESS_RW_INTERLEAVED)) < 0) {
        printf("shift_play: set_access failed: %d (%s)\n", rc, snd_strerror(rc));
        goto fail_pcm;
    }
    if ((rc = snd_pcm_hw_params_set_format(pcm, hw, SND_PCM_FORMAT_S16_LE)) < 0) {
        printf("shift_play: set_format failed: %d (%s)\n", rc, snd_strerror(rc));
        goto fail_pcm;
    }
    if ((rc = snd_pcm_hw_params_set_channels(pcm, hw, channels)) < 0) {
        printf("shift_play: set_channels(%u) failed: %d (%s)\n", channels, rc, snd_strerror(rc));
        goto fail_pcm;
    }
    unsigned int actual_rate = rate;
    if ((rc = snd_pcm_hw_params_set_rate_near(pcm, hw, &actual_rate, NULL)) < 0) {
        printf("shift_play: set_rate(%u) failed: %d (%s)\n", rate, rc, snd_strerror(rc));
        goto fail_pcm;
    }
    unsigned long buf_frames = 4096;
    if ((rc = snd_pcm_hw_params_set_buffer_size_near(pcm, hw, &buf_frames)) < 0) {
        printf("shift_play: set_buffer_size failed: %d (%s)\n", rc, snd_strerror(rc));
        goto fail_pcm;
    }
    if ((rc = snd_pcm_hw_params(pcm, hw)) < 0) {
        printf("shift_play: hw_params failed: %d (%s)\n", rc, snd_strerror(rc));
        goto fail_pcm;
    }

    size_t frame_bytes = (size_t)channels * (size_t)(bits / 8u);
    unsigned long total_frames = (unsigned long)(data_len / frame_bytes);
    const uint8_t *pcm_data = wav + data_off;
    unsigned long written = 0;
    int retries = 0;

    while (written < total_frames) {
        unsigned long chunk = total_frames - written;
        if (chunk > 4096) chunk = 4096;
        long w = snd_pcm_writei(pcm, pcm_data + (size_t)written * frame_bytes, chunk);
        if (w < 0) {
            if (++retries > 5) {
                printf("shift_play: writei failed: %ld (%s)\n", w, snd_strerror((int)w));
                goto fail_pcm;
            }
            snd_pcm_prepare(pcm);
            continue;
        }
        if (w == 0) {
            printf("shift_play: writei returned 0\n");
            goto fail_pcm;
        }
        written += (unsigned long)w;
        retries = 0;
    }

    snd_pcm_drain(pcm);
    snd_pcm_close(pcm);
    free(hw);
    free(wav);
    printf("shift_play: ok dev=%s rate=%u ch=%u frames=%lu\n", dev, actual_rate, channels, total_frames);
    return 0;

fail_pcm:
    snd_pcm_close(pcm);
    free(hw);
    free(wav);
    return 6;
}
