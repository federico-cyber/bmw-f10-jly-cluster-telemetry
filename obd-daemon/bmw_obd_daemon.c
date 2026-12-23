/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
 *
 * BMW F10 535i (N55 PWG MEVD17.2 + ZF 8HP45) — Native THOR Wi-Fi OBD Daemon
 *
 * Target: JLY Allwinner T507 Linux aarch64 (static musl binary, zero runtime deps).
 * Protocol: EdiabasLib / CanAdapterElm on TCP 192.168.4.1:23 (BMW-FAST D-CAN 500k, src=0xF1).
 *
 * STRICTLY READ-ONLY DIAGNOSTICS:
 *   - Uses only UDS 0x22 (ReadDataByIdentifier) and RAM-only UDS 0x2C (slot 0xF300,
 *     cleared cleanly with 2C 03 F3 00 on exit).
 *   - NEVER sends 0x14 (ClearDTC), NEVER writes EEPROM, NEVER sends adapter RESET (FF FF).
 *   - Releases TCP 23 cleanly on SIGTERM/SIGINT so MHD / xHP / BimmerLink / ISTA stay 100% free.
 *
 * Localhost HTTP API (127.0.0.1:8765):
 *   - GET /live.json[?spd=..&gear=..&mode=..&fuel=..&odo=..&out=..&rtc=..&oil_p=..]
 *   - GET /reset   (resets peak holds & session min/max)
 *   - GET /health
 */

#define _GNU_SOURCE
#include <arpa/inet.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#define DEFAULT_THOR_HOST "192.168.4.1"
#define DEFAULT_THOR_PORT 23
#define DEFAULT_HTTP_PORT 8765

#define USB_ROTATE_HIGH_PCT 95.0
#define USB_ROTATE_LOW_PCT  85.0
#define USB_HARD_STOP_PCT   98.0
#define CORR_HOLD_MS        4000LL
#define CSV_FLUSH_MS        1000LL
#define CSV_FSYNC_MS        5000LL
#define RTC_WAIT_MS         2500LL
#define RTC_RENAME_MAX_MS   15000LL
#define RTC_RENAME_MAX_ROWS 5000U

static volatile sig_atomic_t g_stop = 0;

static void handle_signal(int sig) {
    (void)sig;
    g_stop = 1;
}

static int64_t now_mono_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000LL + ts.tv_nsec / 1000000LL;
}

static int64_t now_epoch_ms(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (int64_t)tv.tv_sec * 1000LL + tv.tv_usec / 1000LL;
}

static double safe_f(double v, double fallback) {
    return isfinite(v) ? v : fallback;
}

static uint8_t bmw_cksum(const uint8_t *buf, size_t len) {
    uint32_t s = 0;
    for (size_t i = 0; i < len; i++) s += buf[i];
    return (uint8_t)(s & 0xFF);
}

static uint16_t rd_u16_be(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
}

static int16_t rd_i16_be(const uint8_t *p) {
    return (int16_t)rd_u16_be(p);
}

/* ============================================================================
 * Shared Telemetry State (protected by g_lock)
 * ============================================================================ */

enum {
    DID_RPM = 0,
    DID_AMBIENT,
    DID_BOOST_PRE,
    DID_MAP,
    DID_BOOST_TGT,
    DID_WGDC,
    DID_THROTTLE,
    DID_PEDAL,
    DID_COOLANT,
    DID_OIL_TEMP,
    DID_OIL_PRESS,
    DID_OIL_PRESS_TGT,
    DID_IAT,
    DID_HPFP,
    DID_HPFP_TGT,
    DID_LAMBDA,
    DID_LAMBDA_TGT,
    DID_BATT_IBS,
    DID_KNOCK_FLAG,
    DID_MISF_TOT,
    /* Chunk 2 (indices 20..37) */
    DID_THROTTLE_REQ,
    DID_LPFP,
    DID_STFT,
    DID_LTFT,
    DID_TORQUE,
    DID_REL_LOAD,
    DID_TIMING_C1,
    DID_TIMING_C5,
    DID_TIMING_C3,
    DID_TIMING_C6,
    DID_TIMING_C2,
    DID_TIMING_C4,
    DID_MISF_C1,
    DID_MISF_C2,
    DID_MISF_C3,
    DID_MISF_C4,
    DID_MISF_C5,
    DID_MISF_C6,
    FAST_DID_COUNT,
    AGE_ROUGH_C1 = FAST_DID_COUNT,
    AGE_ROUGH_C2,
    AGE_ROUGH_C3,
    AGE_ROUGH_C4,
    AGE_ROUGH_C5,
    AGE_ROUGH_C6,
    AGE_SPARK_C1,
    AGE_SPARK_C2,
    AGE_SPARK_C3,
    AGE_SPARK_C4,
    AGE_SPARK_C5,
    AGE_SPARK_C6,
    AGE_KREF_C1,
    AGE_KREF_C2,
    AGE_KREF_C3,
    AGE_KREF_C4,
    AGE_KREF_C5,
    AGE_KREF_C6,
    AGE_OIL_PWM,
    AGE_WPUMP_RPM,
    AGE_WPUMP_TEMP,
    AGE_MAF,
    AGE_BATT_SOC,
    AGE_BATT_SOH,
    AGE_ATF_TEMP,
    AGE_TCC,
    AGE_EGS_GEAR,
    AGE_EGS_RPM,
    AGE_CLUTCH_PRESSURE,
    AGE_CLUTCH_TIME,
    AGE_DME_DTC,
    AGE_SPEED,
    AGE_GEAR,
    AGE_DRIVE_MODE,
    AGE_FUEL,
    AGE_ODO,
    AGE_OUT_TEMP,
    AGE_MCU_OIL_PRESS,
    AGE_RTC,
    AGE_CLUSTER_RPM,
    AGE_IBS_CURRENT,
    AGE_IBS_TEMP,
    AGE_WPUMP_TARGET,
    AGE_WPUMP_CURRENT,
    AGE_COUNT
};

/* One column per acquisition source. Shared payloads share a timestamp. */
static const char *const age_names[AGE_COUNT] = {
    [DID_RPM] = "rpm",
    [DID_AMBIENT] = "ambient",
    [DID_BOOST_PRE] = "boost_pre",
    [DID_MAP] = "map",
    [DID_BOOST_TGT] = "boost_tgt",
    [DID_WGDC] = "wgdc",
    [DID_THROTTLE] = "throttle",
    [DID_PEDAL] = "pedal",
    [DID_COOLANT] = "coolant",
    [DID_OIL_TEMP] = "oil_temp",
    [DID_OIL_PRESS] = "oil_press",
    [DID_OIL_PRESS_TGT] = "oil_press_tgt",
    [DID_IAT] = "iat",
    [DID_HPFP] = "hpfp",
    [DID_HPFP_TGT] = "hpfp_tgt",
    [DID_LAMBDA] = "lambda",
    [DID_LAMBDA_TGT] = "lambda_tgt",
    [DID_BATT_IBS] = "batt_ibs",
    [DID_KNOCK_FLAG] = "knock_flag",
    [DID_MISF_TOT] = "misf_tot",
    [DID_THROTTLE_REQ] = "throttle_req",
    [DID_LPFP] = "lpfp",
    [DID_STFT] = "stft",
    [DID_LTFT] = "ltft",
    [DID_TORQUE] = "torque",
    [DID_REL_LOAD] = "rel_load",
    [DID_TIMING_C1] = "timing_c1",
    [DID_TIMING_C5] = "timing_c5",
    [DID_TIMING_C3] = "timing_c3",
    [DID_TIMING_C6] = "timing_c6",
    [DID_TIMING_C2] = "timing_c2",
    [DID_TIMING_C4] = "timing_c4",
    [DID_MISF_C1] = "misf_c1",
    [DID_MISF_C2] = "misf_c2",
    [DID_MISF_C3] = "misf_c3",
    [DID_MISF_C4] = "misf_c4",
    [DID_MISF_C5] = "misf_c5",
    [DID_MISF_C6] = "misf_c6",
    [AGE_ROUGH_C1] = "rough_c1",
    [AGE_ROUGH_C2] = "rough_c2",
    [AGE_ROUGH_C3] = "rough_c3",
    [AGE_ROUGH_C4] = "rough_c4",
    [AGE_ROUGH_C5] = "rough_c5",
    [AGE_ROUGH_C6] = "rough_c6",
    [AGE_SPARK_C1] = "spark_c1",
    [AGE_SPARK_C2] = "spark_c2",
    [AGE_SPARK_C3] = "spark_c3",
    [AGE_SPARK_C4] = "spark_c4",
    [AGE_SPARK_C5] = "spark_c5",
    [AGE_SPARK_C6] = "spark_c6",
    [AGE_KREF_C1] = "kref_c1",
    [AGE_KREF_C2] = "kref_c2",
    [AGE_KREF_C3] = "kref_c3",
    [AGE_KREF_C4] = "kref_c4",
    [AGE_KREF_C5] = "kref_c5",
    [AGE_KREF_C6] = "kref_c6",
    [AGE_OIL_PWM] = "oil_pwm",
    [AGE_WPUMP_RPM] = "wpump_rpm",
    [AGE_WPUMP_TEMP] = "wpump_temp",
    [AGE_MAF] = "maf",
    [AGE_BATT_SOC] = "batt_soc",
    [AGE_BATT_SOH] = "batt_soh",
    [AGE_ATF_TEMP] = "atf_temp",
    [AGE_TCC] = "tcc",
    [AGE_EGS_GEAR] = "egs_gear",
    [AGE_EGS_RPM] = "egs_rpm",
    [AGE_CLUTCH_PRESSURE] = "clutch_pressure",
    [AGE_CLUTCH_TIME] = "clutch_time",
    [AGE_DME_DTC] = "dme_dtc",
    [AGE_SPEED] = "speed",
    [AGE_GEAR] = "gear",
    [AGE_DRIVE_MODE] = "drive_mode",
    [AGE_FUEL] = "fuel",
    [AGE_ODO] = "odo",
    [AGE_OUT_TEMP] = "out_temp",
    [AGE_MCU_OIL_PRESS] = "mcu_oil_press",
    [AGE_RTC] = "rtc",
    [AGE_CLUSTER_RPM] = "cluster_rpm",
    [AGE_IBS_CURRENT] = "ibs_current",
    [AGE_IBS_TEMP] = "ibs_temp",
    [AGE_WPUMP_TARGET] = "wpump_target",
    [AGE_WPUMP_CURRENT] = "wpump_current",
};

typedef struct {
    int64_t acquired_ms[AGE_COUNT];
    double auxiliary[AGE_COUNT - AGE_IBS_CURRENT];
    int64_t boost_block_ms;
    /* Connection & health */
    int thor_ok;
    int dme_ok;
    int egs_ok;
    int block_dids;
    int adapter_type;
    int adapter_ver;
    double adapter_vbat;
    int clamp_byte;
    double poll_hz;
    int64_t last_dme_ms;
    int64_t last_egs_ms;
    char vin[24];
    char status_msg[64];

    /* DME core values */
    double rpm;
    double ambient_hpa;
    double boost_pre_tb_hpa;
    double map_hpa;
    double boost_tgt_hpa;
    double boost_bar;
    double boost_tgt_bar;
    double boost_peak_bar;
    double map_bar;
    double wgdc_pct;
    double throttle_pct;
    double throttle_req_pct;
    double pedal_pct;
    double coolant_c;
    double oil_temp_c;
    double oil_press_abs_bar;
    double oil_press_bar;
    double oil_press_tgt_abs_bar;
    double oil_press_tgt_bar;
    double oil_press_min_bar;
    double oil_pwm_pct;
    double iat_c;
    double hpfp_bar;
    double hpfp_tgt_bar;
    double lpfp_bar;
    double lambda_act;
    double lambda_tgt;
    double afr_act;
    int lambda_cut;
    double stft;
    double ltft;
    double torque_nm;
    double rel_load_pct;
    double maf_kgh;
    double batt_v;
    int batt_soc_ok;
    int batt_soc_pct;   /* 0..100 % State of Charge (IBS) */
    int batt_soh_ok;
    int batt_soh_pct;   /* 1..100 % State of Health (IBS STAT_SOH_WERT = raw - 128) */
    int batt_cap_ah;    /* nominal capacity Ah from AEP_INFO_2[0] */
    int wpump_rpm;
    double wpump_temp_c;
    int knock_flag;

    /* 6-cylinder health (indexed 0..5 = C1..C6) */
    int cyl_timing_valid;
    double timing_c[6];
    double corr_inst[6];
    double corr_hold[6];
    int64_t corr_hold_ts[6];
    double corr_min_sess[6];
    int misf_c[6];
    int misf_tot;
    double rough_c[6];
    double spark_c[6];
    double kref_c[6];

    /* EGS ZF 8HP45 */
    int atf_valid;
    double atf_temp_c;
    double atf_max_c;
    int tcc_state;
    int egs_gear;
    int egs_in_rpm;
    int egs_out_rpm;
    int clutch_valid;
    int clutch_p[5];   /* A..E mbar */
    int clutch_t[5];   /* A..E ms */

    /* MCU fields pushed from QML via GET /live.json?... */
    int mcu_valid;
    int mcu_speed_kmh;
    int cluster_rpm;
    char mcu_gear[8];
    char mcu_mode[16];
    int mcu_fuel_pct;
    int mcu_odo_km;
    double mcu_out_temp_c;
    int mcu_oil_press_pct;
    char mcu_rtc[24];

    /* DME DTC memory (UDS 0x19 0x02 0x0C, read-only) */
    int dtc_ok;
    int dtc_cnt;
    int dtc_active_cnt;
    int64_t last_dtc_ms;
    char dtc_codes[128];   /* space-separated hex codes for UI, e.g. "118402 135704" */
    char dtc_csv[128];     /* semicolon-separated hex codes for CSV, e.g. "118402;135704" */
    char dtc_detail[256];  /* detailed codes + status bytes for dme_dtc.log */

    /* USB & CSV state */
    int usb_mounted;
    double usb_pct;
    double usb_free_gb;
    double usb_total_gb;
    int csv_active;
    int csv_full_stop;
    int usb_rotated_cnt;
    uint32_t csv_rows;
    unsigned csv_pending, csv_dropped;
    int64_t csv_start_ms;
    int csv_elapsed_sec;
    char csv_name[64];
    char usb_path[128];
} telemetry_t;

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static telemetry_t g_tel;

/* Config */
static char g_thor_host[64] = DEFAULT_THOR_HOST;
static int g_thor_port = DEFAULT_THOR_PORT;
static int g_http_port = DEFAULT_HTTP_PORT;
static char g_usb_override[128] = "";
static double g_rot_high_pct = USB_ROTATE_HIGH_PCT;
static double g_rot_low_pct  = USB_ROTATE_LOW_PCT;
static int g_verbose = 0;

/* MHD map slot, read from the tach needle while the MHD+ menu is open.
 * In that menu the DME drives the cluster tach to slot x 1000 rpm while the
 * real engine speed (UDS) differs. 0 = unknown. Protected by g_lock. */
#define MHD_HOLD_MS 700
#define MHD_EXIT_MS 1500
typedef struct {
    int map;            /* 1..4, 0 unknown */
    int cand;           /* thousand currently held by the needle, -1 none */
    int64_t cand_since;
    int64_t cand_last_ms; /* last sample that confirmed the candidate */
    int in_menu;
    int frozen;         /* another menu page was seen: stop following */
    int64_t last_menu_ms;
} mhd_map_t;
static mhd_map_t g_mhd = { 0, -1, 0, 0, 0, 0, 0 };
static char g_mhd_state_path[256] = "/etc/logging/mhd_map.state";
static int g_mhd_seen = 0;          /* slot read from the needle since this start */
static int g_mhd_saved = 0;         /* slot currently in the state file */
static int64_t g_mhd_save_try_ms = 0;

#define MHD_GAP_MS 400
/* Returns 1 when a slot 1..4 was read from the needle (also when it confirms the remembered one). */
static int mhd_map_update(mhd_map_t *m, int cluster_rpm, double dme_rpm, int fresh, int64_t now_ms) {
    int slot = -1;
    if (fresh && cluster_rpm >= 0 && isfinite(dme_rpm)) {
        int k = (cluster_rpm + 500) / 1000;
        if (abs(cluster_rpm - k * 1000) <= 30 && fabs((double)cluster_rpm - dme_rpm) >= 150.0) slot = k;
    }
    if (slot < 0) {
        m->cand = -1;
        if (m->in_menu && now_ms - m->last_menu_ms > MHD_EXIT_MS) m->in_menu = m->frozen = 0;
        return 0;
    }
    /* The hold must be made of consecutive samples, not two isolated ones. */
    if (slot != m->cand || now_ms - m->cand_last_ms > MHD_GAP_MS) { m->cand = slot; m->cand_since = now_ms; }
    m->cand_last_ms = now_ms;
    if (m->in_menu) m->last_menu_ms = now_ms; /* still browsing: do not let the session expire */
    if (now_ms - m->cand_since < MHD_HOLD_MS) return 0;
    m->in_menu = 1;
    m->last_menu_ms = now_ms;
    if (m->frozen) return 0;
    if (slot < 1 || slot > 4) { m->frozen = 1; return 0; }
    m->map = slot;
    return 1;
}

static void mhd_map_load(void) {
    FILE *fp = fopen(g_mhd_state_path, "r");
    int v = 0;
    if (!fp) return;
    if (fscanf(fp, "%d", &v) == 1 && v >= 1 && v <= 4) g_mhd.map = g_mhd_saved = v;
    fclose(fp);
}

static int mhd_map_save(int map) {
    char tmp[sizeof(g_mhd_state_path) + 8];
    snprintf(tmp, sizeof(tmp), "%s.tmp", g_mhd_state_path);
    FILE *fp = fopen(tmp, "w");
    int ok = fp != NULL;
    if (fp) {
        ok = fprintf(fp, "%d\n", map) > 0;
        ok = fflush(fp) == 0 && ok;
        ok = fsync(fileno(fp)) == 0 && ok;
        ok = fclose(fp) == 0 && ok;
    }
    if (ok) ok = rename(tmp, g_mhd_state_path) == 0;
    int err = errno;
    if (ok) {
        /* Make the rename itself durable across a power cut. */
        char dir[sizeof(g_mhd_state_path)];
        snprintf(dir, sizeof(dir), "%s", g_mhd_state_path);
        char *slash = strrchr(dir, '/');
        if (slash) {
            *(slash == dir ? slash + 1 : slash) = '\0';
            int dfd = open(dir, O_RDONLY);
            if (dfd >= 0) { fsync(dfd); close(dfd); }
        }
    } else {
        unlink(tmp);
    }
    fprintf(stderr, "[mhd] map slot %d %s (%s%s%s)\n", map, ok ? "saved" : "NOT saved", g_mhd_state_path,
            ok ? "" : ": ", ok ? "" : strerror(err));
    return ok;
}
static int g_sim_rtc_1970 = 0;

/* ============================================================================
 * DME Fast Block Specification (0xF300 — max 40 DIDs, 2 chunks of 19/18)
 * ============================================================================ */

#define CHUNK1_COUNT 20

typedef struct {
    uint16_t did;
    uint8_t  len;
} did_spec_t;

static const did_spec_t g_fast_dids[FAST_DID_COUNT] = {
    [DID_RPM]          = { 0x4807, 2 },
    [DID_AMBIENT]      = { 0x4201, 2 },
    [DID_BOOST_PRE]    = { 0x4205, 2 },
    [DID_MAP]          = { 0x4A2D, 2 },
    [DID_BOOST_TGT]    = { 0x4AB0, 2 },
    [DID_WGDC]         = { 0x4AAB, 2 },
    [DID_THROTTLE]     = { 0x4600, 2 },
    [DID_PEDAL]        = { 0x480B, 2 },
    [DID_COOLANT]      = { 0x4300, 1 },
    [DID_OIL_TEMP]     = { 0x4402, 2 },
    [DID_OIL_PRESS]    = { 0x586F, 2 },
    [DID_OIL_PRESS_TGT]= { 0x5862, 2 },
    [DID_IAT]          = { 0x580F, 1 },
    [DID_HPFP]         = { 0x58EF, 2 },
    [DID_HPFP_TGT]     = { 0x4AC4, 2 },
    [DID_LAMBDA]       = { 0x4A50, 2 },
    [DID_LAMBDA_TGT]   = { 0x4704, 2 },
    [DID_BATT_IBS]     = { 0x5853, 2 },
    [DID_KNOCK_FLAG]   = { 0x4A36, 1 },
    [DID_MISF_TOT]     = { 0x58DB, 2 },
    /* Chunk 2 */
    [DID_THROTTLE_REQ] = { 0x4601, 2 },
    [DID_LPFP]         = { 0x58F3, 2 },
    [DID_STFT]         = { 0x5806, 2 },
    [DID_LTFT]         = { 0x4A85, 2 },
    [DID_TORQUE]       = { 0x5891, 2 },
    [DID_REL_LOAD]     = { 0x5813, 1 },
    [DID_TIMING_C1]    = { 0x4A49, 2 },
    [DID_TIMING_C5]    = { 0x4A4A, 2 },
    [DID_TIMING_C3]    = { 0x4A4C, 2 },
    [DID_TIMING_C6]    = { 0x4A4D, 2 },
    [DID_TIMING_C2]    = { 0x4A4E, 2 },
    [DID_TIMING_C4]    = { 0x4A4F, 2 },
    [DID_MISF_C1]      = { 0x4B23, 2 },
    [DID_MISF_C2]      = { 0x4B24, 2 },
    [DID_MISF_C3]      = { 0x4B25, 2 },
    [DID_MISF_C4]      = { 0x4B30, 2 },
    [DID_MISF_C5]      = { 0x4B31, 2 },
    [DID_MISF_C6]      = { 0x4B32, 2 },
};

/* Background health readings: one every 20 ticks, 320 ticks per DID. */
static const uint16_t g_slow_dme_dids[] = {
    0x58B1, 0x58B5, 0x58B3, 0x58B6, 0x58B2, 0x58B4, /* SparkBurn C1..C6 */
    0x4A37, 0x4A38, 0x4A39, 0x4A3A, 0x4A3B, 0x4A3C, /* KnockRef C1..C6 */
    0x4AAA, /* Oil solenoid PWM */
    0x58EA, /* Water pump RPM */
    0x58EC, /* Water pump Temp */
    0x5916, /* Battery relative SoC % */
};
#define SLOW_DME_COUNT (sizeof(g_slow_dme_dids) / sizeof(g_slow_dme_dids[0]))

/* Disjoint odd slots leave even ticks for the fast chunk-2 fallback. No
 * catch-up bursts after a slow reply. Actual wall-clock periods vary. */
static uint16_t scheduled_dme(uint32_t tick) {
    switch (tick % 20) {
    case 1: return 0x4ABC;                           /* MAF */
    case 5: case 15: return 0x4A30 + (tick / 10) % 6; /* RoughRun */
    case 7: return g_slow_dme_dids[(tick / 20) % SLOW_DME_COUNT];
    default: return 0;
    }
}

/* Additional read-only channels, one at a time in a previously unused slot.
 * Never infer a physical speed multiplier from the byte-sized pump signal. */
enum { AUX_COUNT = AGE_COUNT - AGE_IBS_CURRENT };
static const struct {
    uint16_t did;
    uint8_t bytes;
    double scale, offset;
} aux_dids[AUX_COUNT] = {
    [AGE_IBS_CURRENT - AGE_IBS_CURRENT] = {0x5852, 2, 0.02, -200.0},
    [AGE_IBS_TEMP - AGE_IBS_CURRENT] = {0x5854, 1, 0.75, -48.0},
    [AGE_WPUMP_TARGET - AGE_IBS_CURRENT] = {0x4306, 1, 1.0, 0.0},
    [AGE_WPUMP_CURRENT - AGE_IBS_CURRENT] = {0x58ED, 1, 0.5, 0.0},
};

static int scheduled_aux(uint32_t tick) {
    return tick % 20 == 9 ? (int)((tick / 20) % AUX_COUNT) : -1;
}

static int apply_aux(telemetry_t *t, int i, const uint8_t *p, size_t len, int64_t now) {
    t->acquired_ms[AGE_IBS_CURRENT + i] = 0;
    if (len != aux_dids[i].bytes) return 0;
    uint16_t raw = len == 2 ? rd_u16_be(p) : p[0];
    /* Conservatively omit full-scale codes pending vehicle validation. */
    if (raw == (len == 2 ? UINT16_MAX : UINT8_MAX)) return 0;
    t->auxiliary[i] = raw * aux_dids[i].scale + aux_dids[i].offset;
    t->acquired_ms[AGE_IBS_CURRENT + i] = now;
    return 1;
}

/* Log transitions only. A timeout does not set the response length. */
static void priority_result(int64_t *retry, uint16_t did, int valid, int rc,
                            const uint8_t *resp, size_t len, int64_t now) {
    if (valid) {
        if (*retry) fprintf(stderr, "[obd] DID %04X recovered\n", did);
        *retry = 0;
        return;
    }
    if (!*retry) {
        if (rc != 1) len = 0;
        int nrc = len >= 3 && resp[0] == 0x7F ? resp[2] : -1;
        fprintf(stderr, "[obd] DID %04X unavailable rc=%d len=%zu nrc=%d retry=10s\n",
                did, rc, len, nrc);
    }
    *retry = now + 10000;
}

static uint16_t scheduled_egs(uint32_t tick, int dme_alive, int gear_ready) {
    static const uint16_t cycle[] = { 0xDA12, 0xDA22, 0xDA12, 0xDA2A };
    if (!dme_alive) {
        if (gear_ready && tick % 5 == 4) return 0xDA2E;
        return cycle[tick % 5 == 4 ? 0 : tick % 5];
    }
    if (tick % 20 == 11 && gear_ready) return 0xDA2E;
    return tick % 10 == 3 ? cycle[(tick / 10) % 4] : 0;
}

/* ============================================================================
 * TCP + BMW-FAST / CanAdapterElm Transport
 * ============================================================================ */

static int tcp_connect_timeout(const char *host, int port, int timeout_ms) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;

    int flags = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, flags | O_NONBLOCK);

    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_port = htons((uint16_t)port);
    if (inet_pton(AF_INET, host, &sa.sin_addr) != 1) {
        close(fd);
        return -1;
    }

    int rc = connect(fd, (struct sockaddr *)&sa, sizeof(sa));
    if (rc < 0 && errno != EINPROGRESS) {
        close(fd);
        return -1;
    }

    if (rc < 0) {
        fd_set wfds;
        FD_ZERO(&wfds);
        FD_SET(fd, &wfds);
        struct timeval tv;
        tv.tv_sec = timeout_ms / 1000;
        tv.tv_usec = (timeout_ms % 1000) * 1000;
        int sr = select(fd + 1, NULL, &wfds, NULL, &tv);
        if (sr <= 0) {
            close(fd);
            return -1;
        }
        int so_err = 0;
        socklen_t slen = sizeof(so_err);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &slen) < 0 || so_err != 0) {
            close(fd);
            return -1;
        }
    }

    fcntl(fd, F_SETFL, flags);
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &one, sizeof(one));
#ifdef TCP_KEEPIDLE
    int keep_idle = 5;
    int keep_intvl = 2;
    int keep_cnt = 2;
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPIDLE, &keep_idle, sizeof(keep_idle));
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &keep_intvl, sizeof(keep_intvl));
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT, &keep_cnt, sizeof(keep_cnt));
#endif
    return fd;
}

static int send_all(int fd, const uint8_t *buf, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = send(fd, buf + sent, len - sent, MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) return -1;
        sent += (size_t)n;
    }
    return 0;
}

static int recv_exact_deadline(int fd, uint8_t *buf, size_t n, int64_t deadline_ms) {
    size_t got = 0;
    while (got < n) {
        if (g_stop) return -2;
        int64_t rem = deadline_ms - now_mono_ms();
        if (rem <= 0) return 0; /* timeout */
        fd_set rfds;
        FD_ZERO(&rfds);
        FD_SET(fd, &rfds);
        struct timeval tv;
        tv.tv_sec = (long)(rem / 1000);
        tv.tv_usec = (long)((rem % 1000) * 1000);
        int sr = select(fd + 1, &rfds, NULL, NULL, &tv);
        if (sr < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (sr == 0) return 0;
        ssize_t r = recv(fd, buf + got, n - got, 0);
        if (r < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (r == 0) return -1; /* EOF */
        got += (size_t)r;
    }
    return 1;
}

static void drain_fd(int fd, int max_ms) {
    int64_t end = now_mono_ms() + max_ms;
    uint8_t tmp[512];
    while (now_mono_ms() < end) {
        fd_set rfds;
        FD_ZERO(&rfds);
        FD_SET(fd, &rfds);
        struct timeval tv = { 0, 20000 };
        int sr = select(fd + 1, &rfds, NULL, NULL, &tv);
        if (sr <= 0) break;
        ssize_t r = recv(fd, tmp, sizeof(tmp), 0);
        if (r <= 0) break;
    }
}

static size_t build_bmwfast(uint8_t *out, uint8_t tgt, uint8_t src,
                            const uint8_t *payload, size_t plen) {
    size_t pos = 0;
    if (plen <= 63) {
        out[pos++] = (uint8_t)(0x80 | plen);
        out[pos++] = tgt;
        out[pos++] = src;
    } else if (plen <= 255) {
        out[pos++] = 0x80;
        out[pos++] = tgt;
        out[pos++] = src;
        out[pos++] = (uint8_t)plen;
    } else {
        out[pos++] = 0x80;
        out[pos++] = tgt;
        out[pos++] = src;
        out[pos++] = 0x00;
        out[pos++] = (uint8_t)((plen >> 8) & 0xFF);
        out[pos++] = (uint8_t)(plen & 0xFF);
    }
    memcpy(out + pos, payload, plen);
    pos += plen;
    out[pos] = bmw_cksum(out, pos);
    return pos + 1;
}

/* Returns: 1=ok, 0=timeout, -1=socket error, -2=stop */
static int recv_bmwfast_frame(int fd, uint8_t *tgt_out, uint8_t *src_out,
                              uint8_t *payload_out, size_t max_plen, size_t *plen_out,
                              uint8_t *raw_out, size_t *raw_len_out, int64_t deadline_ms) {
    uint8_t hdr[3];
    int rc = recv_exact_deadline(fd, hdr, 3, deadline_ms);
    if (rc <= 0) return rc;

    size_t rpos = 0;
    uint8_t raw_local[600];
    memcpy(raw_local, hdr, 3);
    rpos = 3;

    uint8_t fmt = hdr[0];
    *tgt_out = hdr[1];
    *src_out = hdr[2];
    size_t dlen = fmt & 0x3F;
    if (dlen == 0) {
        uint8_t b3 = 0;
        rc = recv_exact_deadline(fd, &b3, 1, deadline_ms);
        if (rc <= 0) return rc;
        raw_local[rpos++] = b3;
        if (b3 == 0) {
            uint8_t b45[2];
            rc = recv_exact_deadline(fd, b45, 2, deadline_ms);
            if (rc <= 0) return rc;
            raw_local[rpos++] = b45[0];
            raw_local[rpos++] = b45[1];
            dlen = ((size_t)b45[0] << 8) | b45[1];
        } else {
            dlen = b3;
        }
    }
    if (rpos + dlen + 1 > sizeof(raw_local)) {
        drain_fd(fd, 50);
        return 0;
    }
    rc = recv_exact_deadline(fd, raw_local + rpos, dlen + 1, deadline_ms);
    if (rc <= 0) return rc;

    uint8_t ck_calc = bmw_cksum(raw_local, rpos + dlen);
    uint8_t ck_got  = raw_local[rpos + dlen];
    if (ck_calc != ck_got) {
        return 0;
    }
    size_t copy_len = (dlen <= max_plen) ? dlen : max_plen;
    memcpy(payload_out, raw_local + rpos, copy_len);
    *plen_out = copy_len;
    if (raw_out && raw_len_out) {
        memcpy(raw_out, raw_local, rpos + dlen + 1);
        *raw_len_out = rpos + dlen + 1;
    }
    return 1;
}

static int thor_adapter_cmd(int fd, uint8_t hi, uint8_t lo,
                            uint8_t *resp_pld, size_t max_rlen, size_t *rlen_out,
                            int timeout_ms) {
    uint8_t cmd[2] = { hi, lo };
    uint8_t tx[16];
    size_t txlen = build_bmwfast(tx, 0xF1, 0xF1, cmd, 2);
    drain_fd(fd, 30);
    if (send_all(fd, tx, txlen) < 0) return -1;

    int64_t deadline = now_mono_ms() + timeout_ms;
    while (now_mono_ms() < deadline) {
        uint8_t tgt = 0, src = 0;
        uint8_t raw[64];
        size_t rawlen = 0, plen = 0;
        int rc = recv_bmwfast_frame(fd, &tgt, &src, resp_pld, max_rlen, &plen, raw, &rawlen, deadline);
        if (rc < 0) return rc;
        if (rc == 0) break;
        if (rawlen == txlen && memcmp(raw, tx, txlen) == 0) continue; /* skip echo */
        *rlen_out = plen;
        return 1;
    }
    return 0;
}

/* RAM-only ISOTP wake ping (00 03 02 01 07 ...) when CAN_ENABLED==0 — NO reset, NO EEPROM! */
static void thor_wake_can_ram(int fd) {
    uint8_t pkt[16] = {
        0x00, 0x03, 0x02, 0x01, 0x07,
        0x00, 0x00,
        0x07, 0xDF, 0x07, 0xE8,
        0x00, 0x02,
        0x01, 0x00,
        0x00
    };
    pkt[15] = bmw_cksum(pkt, 15);
    drain_fd(fd, 30);
    if (send_all(fd, pkt, sizeof(pkt)) == 0) {
        drain_fd(fd, 220);
    }
}

/* Pure BMW-FAST UDS request (src=0xF1). Returns 1=ok, 0=timeout, -1=socket err, -2=stop */
static int thor_uds_req(int fd, uint8_t ecu, const uint8_t *req, size_t req_len,
                        uint8_t *resp, size_t max_resp, size_t *resp_len, int timeout_ms) {
    uint8_t tx[300];
    if (req_len > 260) return 0;
    size_t txlen = build_bmwfast(tx, ecu, 0xF1, req, req_len);
    if (send_all(fd, tx, txlen) < 0) return -1;

    int64_t deadline = now_mono_ms() + timeout_ms;
    while (now_mono_ms() < deadline) {
        uint8_t tgt = 0, src = 0;
        uint8_t raw[600];
        size_t rawlen = 0, plen = 0;
        int rc = recv_bmwfast_frame(fd, &tgt, &src, resp, max_resp, &plen, raw, &rawlen, deadline);
        if (rc < 0) return rc;
        if (rc == 0) {
            drain_fd(fd, 30);
            return 0;
        }
        /* Skip TX echo */
        if ((rawlen == txlen && memcmp(raw, tx, txlen) == 0) || (tgt == ecu && src == 0xF1)) {
            continue;
        }
        if (tgt == 0xF1 && src == ecu) {
            /* Handle UDS 0x7F <sid> 0x78 ResponsePending */
            if (plen >= 3 && resp[0] == 0x7F && resp[1] == req[0] && resp[2] == 0x78) {
                deadline = now_mono_ms() + timeout_ms;
                continue;
            }
            /* Anti-desync SID filter: discard stale/out-of-order responses */
            uint8_t exp_pos = (uint8_t)(req[0] + 0x40);
            if (!(plen >= 1 && (resp[0] == exp_pos || (resp[0] == 0x7F && plen >= 3 && resp[1] == req[0])))) {
                continue;
            }
            /* A late positive reply to another ReadDataByIdentifier has
             * the same SID. Never credit its data or timestamp to this DID. */
            if (req_len == 3 && req[0] == 0x22 && resp[0] == 0x62 &&
                (plen < 3 || memcmp(resp + 1, req + 1, 2) != 0)) continue;
            *resp_len = plen;
            return 1;
        }
    }
    return 0;
}

/* ============================================================================
 * Steering wheel buttons (SZL 0x02, UDS 22 D0 81), enabled by --wheel
 * Verified live on the F10: payload byte 6 = voice button, byte 8 = right thumbwheel
 * (1 pressed, 2 one click down, 3 one click up). One read through the THOR takes ~44 ms.
 * ============================================================================ */
#define WHEEL_ECU 0x02
#define WHEEL_LEN 14
#define WHEEL_RING 32
#define WHEEL_LONG_MS 700
#define WHEEL_MENU_HOLD_MS 1500   /* menu mode ends if the cluster stops asking */
#define WHEEL_SPEED_MAX_AGE_MS 3000
#define WHEEL_MENU_DME_MS 1000    /* in menu mode the DME block is read once per second */

typedef struct {
    int down, done;               /* done = this press has already given its event */
    int64_t since_ms;
} wheel_btn_t;

typedef struct {
    uint32_t seq;                 /* number of the newest event, 0 = none yet */
    char ev[WHEEL_RING];          /* ev[n % WHEEL_RING] = event number n: u d e E v V */
    int primed, roll;
    wheel_btn_t press, voice;
    int64_t last_ok_ms;
} wheel_t;

static int g_wheel_en;
static int g_wheel_voice;         /* voice button reported too (--wheel-voice) */
static wheel_t g_wheel;           /* protected by g_lock */
static int64_t g_wheel_menu_until; /* protected by g_lock */

/* A read costs a third of the telemetry rate (issue #23): with the menu closed only when parked,
 * with the menu open also while moving, never under load. Speed unknown or old = moving. */
static int wheel_wanted(const telemetry_t *t, int menu, int64_t now) {
    if (t->dme_ok && (t->rpm > 3500.0 || t->pedal_pct > 50.0)) return 0;
    int64_t at = t->acquired_ms[AGE_SPEED];
    return menu || (at > 0 && now - at <= WHEEL_SPEED_MAX_AGE_MS && t->mcu_speed_kmh < 3);
}

static void wheel_push(wheel_t *w, char c) {
    w->seq++;
    w->ev[w->seq % WHEEL_RING] = c;
}

/* Short press: event at the release. Long press: event as soon as WHEEL_LONG_MS is reached. */
static void wheel_button(wheel_t *w, wheel_btn_t *b, int down, char short_ev, char long_ev, int64_t now) {
    if (down && !b->down) {
        b->since_ms = now;
        b->done = 0;
    }
    if (down && !b->done && now - b->since_ms >= WHEEL_LONG_MS) {
        b->done = 1;
        wheel_push(w, long_ev);
    }
    if (!down && b->down && !b->done) wheel_push(w, short_ev);
    b->down = down;
}

/* A button held while reading starts (or resumes after a gap) is not an event. */
static void wheel_update(wheel_t *w, const uint8_t *p, int use_voice, int64_t now) {
    int voice = use_voice && p[6] == 1, press = p[8] == 1;
    int roll = p[8] == 2 ? 2 : p[8] == 3 ? 3 : 0;
    if (!w->primed || now - w->last_ok_ms > 1000) {
        w->primed = 1;
        w->roll = roll;
        w->press = (wheel_btn_t){ press, 1, now };
        w->voice = (wheel_btn_t){ voice, 1, now };
        w->last_ok_ms = now;
        return;
    }
    w->last_ok_ms = now;
    if (roll && roll != w->roll) wheel_push(w, roll == 3 ? 'u' : 'd');
    w->roll = roll;
    wheel_button(w, &w->press, press, 'e', 'E', now);
    wheel_button(w, &w->voice, voice, 'v', 'V', now);
}

/* Events after number `after`; a negative or unknown number only returns the current one. */
static int wheel_json(const wheel_t *w, int enabled, int64_t now, long after, char *buf, size_t sz) {
    char list[WHEEL_RING + 1];
    size_t n = 0;
    if (after >= 0 && (unsigned long)after <= w->seq) {
        uint32_t from = (uint32_t)after;
        if (w->seq - from > WHEEL_RING) from = w->seq - WHEEL_RING;
        while (from < w->seq) list[n++] = w->ev[++from % WHEEL_RING];
    }
    list[n] = '\0';
    int ok = enabled && w->last_ok_ms > 0 && now - w->last_ok_ms <= 3000;
    return snprintf(buf, sz, "{\"on\":%d,\"ok\":%d,\"seq\":%u,\"ev\":\"%s\"}", enabled, ok, w->seq, list);
}

/* Reads the buttons once. Returns the thor_uds_req() code (-1 / -2 = leave the session). */
static int poll_wheel(int fd, int *fails, int64_t *retry_ms) {
    static const uint8_t rq[3] = { 0x22, 0xD0, 0x81 };
    uint8_t resp[64];
    size_t rlen = 0;
    int rc = thor_uds_req(fd, WHEEL_ECU, rq, 3, resp, sizeof(resp), &rlen, 200);
    if (rc < 0) return rc;
    int64_t now = now_mono_ms();
    if (rc == 1 && rlen >= 3 + WHEEL_LEN && resp[0] == 0x62) {
        *fails = 0;
        pthread_mutex_lock(&g_lock);
        wheel_update(&g_wheel, resp + 3, g_wheel_voice, now);
        pthread_mutex_unlock(&g_lock);
    } else if (++*fails >= 3) {
        /* no answer from the column: do not slow the telemetry down */
        *fails = 0;
        *retry_ms = now + 10000;
        if (g_verbose) fprintf(stderr, "[obd] wheel buttons not readable rc=%d, retry in 10s\n", rc);
    }
    return rc;
}

/* ============================================================================
 * DME & EGS Decoders (verified live against BMW F10 535i N55 + ZF 8HP45)
 * ============================================================================ */

static void apply_fast_did(telemetry_t *t, int idx, const uint8_t *p, int64_t now_ms) {
    switch (idx) {
    case DID_RPM:
        t->rpm = rd_u16_be(p) * 0.25;
        break;
    case DID_AMBIENT:
        t->ambient_hpa = rd_u16_be(p) * 0.0390625;
        break;
    case DID_BOOST_PRE:
        t->boost_pre_tb_hpa = rd_u16_be(p) * 0.078125;
        break;
    case DID_MAP:
        t->map_hpa = rd_u16_be(p) * 0.078125;
        break;
    case DID_BOOST_TGT:
        t->boost_tgt_hpa = rd_u16_be(p) * 0.0390625;
        break;
    case DID_WGDC:
        t->wgdc_pct = rd_u16_be(p) * 0.00152588;
        break;
    case DID_THROTTLE: {
        double v = rd_i16_be(p) * 0.02441406;
        if (v < 0.0) v = 0.0;
        if (v > 100.0) v = 100.0;
        t->throttle_pct = v;
        break;
    }
    case DID_THROTTLE_REQ: {
        double v = rd_u16_be(p) * 0.00152588;
        if (v > 100.0) v = 100.0;
        t->throttle_req_pct = v;
        break;
    }
    case DID_PEDAL: {
        double v = rd_u16_be(p) * 0.0015259;
        if (v > 100.0) v = 100.0;
        t->pedal_pct = v;
        break;
    }
    case DID_COOLANT:
        t->coolant_c = p[0] * 0.75 - 48.0;
        break;
    case DID_OIL_TEMP:
        t->oil_temp_c = rd_u16_be(p) * 0.75 - 48.0;
        break;
    case DID_OIL_PRESS:
        t->oil_press_abs_bar = rd_i16_be(p) * 0.001;
        break;
    case DID_OIL_PRESS_TGT:
        t->oil_press_tgt_abs_bar = rd_u16_be(p) * 0.001;
        break;
    case DID_IAT:
        t->iat_c = p[0] * 0.75 - 48.0;
        break;
    case DID_HPFP:
        t->hpfp_bar = rd_u16_be(p) * 0.005;
        break;
    case DID_HPFP_TGT:
        t->hpfp_tgt_bar = rd_u16_be(p) * 0.005;
        break;
    case DID_LPFP:
        t->lpfp_bar = rd_u16_be(p) * 0.001;
        break;
    case DID_LAMBDA: {
        uint16_t raw = rd_u16_be(p);
        if (raw >= 0xFFE0) {
            t->lambda_cut = 1;
            t->lambda_act = 2.0;
            t->afr_act = 29.4;
        } else {
            t->lambda_cut = 0;
            t->lambda_act = raw * 0.00024414;
            t->afr_act = t->lambda_act * 14.7;
        }
        break;
    }
    case DID_LAMBDA_TGT:
        t->lambda_tgt = rd_u16_be(p) * 0.00024414;
        break;
    case DID_STFT:
        t->stft = rd_u16_be(p) * 0.00003052;
        break;
    case DID_LTFT:
        t->ltft = rd_u16_be(p) * 0.00003052;
        break;
    case DID_TORQUE:
        t->torque_nm = rd_i16_be(p) * 0.5;
        break;
    case DID_REL_LOAD:
        t->rel_load_pct = p[0] * 0.75;
        break;
    case DID_BATT_IBS:
        t->batt_v = rd_u16_be(p) * 0.001;
        break;
    case DID_KNOCK_FLAG:
        t->knock_flag = p[0] ? 1 : 0;
        break;
    case DID_MISF_TOT:
        t->misf_tot = rd_u16_be(p);
        break;
    case DID_TIMING_C1: t->timing_c[0] = rd_i16_be(p) * 0.1; t->cyl_timing_valid = 1; break;
    case DID_TIMING_C2: t->timing_c[1] = rd_i16_be(p) * 0.1; t->cyl_timing_valid = 1; break;
    case DID_TIMING_C3: t->timing_c[2] = rd_i16_be(p) * 0.1; t->cyl_timing_valid = 1; break;
    case DID_TIMING_C4: t->timing_c[3] = rd_i16_be(p) * 0.1; t->cyl_timing_valid = 1; break;
    case DID_TIMING_C5: t->timing_c[4] = rd_i16_be(p) * 0.1; t->cyl_timing_valid = 1; break;
    case DID_TIMING_C6: t->timing_c[5] = rd_i16_be(p) * 0.1; t->cyl_timing_valid = 1; break;
    case DID_MISF_C1: t->misf_c[0] = rd_u16_be(p); break;
    case DID_MISF_C2: t->misf_c[1] = rd_u16_be(p); break;
    case DID_MISF_C3: t->misf_c[2] = rd_u16_be(p); break;
    case DID_MISF_C4: t->misf_c[3] = rd_u16_be(p); break;
    case DID_MISF_C5: t->misf_c[4] = rd_u16_be(p); break;
    case DID_MISF_C6: t->misf_c[5] = rd_u16_be(p); break;
    default: return;
    }
    t->acquired_ms[idx] = now_ms;
}

static void recompute_derived(telemetry_t *t, int64_t now_ms) {
    double amb = (t->ambient_hpa > 600.0 && t->ambient_hpa < 1150.0) ? t->ambient_hpa : 1013.25;
    double amb_bar = amb * 0.001;

    t->boost_bar = (t->boost_pre_tb_hpa - amb) * 0.001;
    t->boost_tgt_bar = (t->boost_tgt_hpa - amb) * 0.001;
    t->map_bar = (t->map_hpa - amb) * 0.001;
    if (t->boost_bar > t->boost_peak_bar) {
        t->boost_peak_bar = t->boost_bar;
    }

    double op_g = t->oil_press_abs_bar - amb_bar;
    if (op_g < 0.0) op_g = 0.0;
    t->oil_press_bar = op_g;

    double opt_g = t->oil_press_tgt_abs_bar - amb_bar;
    if (opt_g < 0.0) opt_g = 0.0;
    t->oil_press_tgt_bar = opt_g;

    if (t->rpm >= 500.0 && op_g > 0.05 && op_g < t->oil_press_min_bar) {
        t->oil_press_min_bar = op_g;
    }

    /* Per-cylinder knock/timing correction relative to cylinder max under real load */
    if (t->cyl_timing_valid) {
        int under_load = (t->rpm >= 1500.0 && t->pedal_pct >= 20.0 && t->throttle_pct >= 20.0);
        double max_t = t->timing_c[0];
        for (int i = 1; i < 6; i++) {
            if (t->timing_c[i] > max_t) max_t = t->timing_c[i];
        }
        for (int i = 0; i < 6; i++) {
            double c = 0.0;
            if (under_load) {
                c = t->timing_c[i] - max_t;
                if (c > -0.4) c = 0.0; /* ignore <=0.4 deg jitter */
                if (c < -15.0) c = -15.0;
            }
            t->corr_inst[i] = c;
            if (c < t->corr_hold[i] || (now_ms - t->corr_hold_ts[i]) > CORR_HOLD_MS) {
                t->corr_hold[i] = c;
                t->corr_hold_ts[i] = now_ms;
            } else if (c < -0.4 && c <= t->corr_hold[i] + 0.1) {
                t->corr_hold_ts[i] = now_ms;
            }
            if (c < t->corr_min_sess[i]) {
                t->corr_min_sess[i] = c;
            }
        }
    }
}

static void apply_slow_dme_did(telemetry_t *t, uint16_t did, const uint8_t *p, size_t plen) {
    if (did >= 0x4A30 && did <= 0x4A35 && plen >= 2) {
        t->rough_c[did - 0x4A30] = rd_i16_be(p) * 0.00631593;
        t->acquired_ms[AGE_ROUGH_C1 + did - 0x4A30] = now_mono_ms();
    } else if (did >= 0x4A37 && did <= 0x4A3C && plen >= 2) {
        t->kref_c[did - 0x4A37] = rd_u16_be(p) * 0.00488281;
        t->acquired_ms[AGE_KREF_C1 + did - 0x4A37] = now_mono_ms();
    } else if (did == 0x58B1 && plen >= 2) { t->spark_c[0] = rd_u16_be(p) * 0.001;
        t->acquired_ms[AGE_SPARK_C1] = now_mono_ms();
    } else if (did == 0x58B5 && plen >= 2) { t->spark_c[1] = rd_u16_be(p) * 0.001;
        t->acquired_ms[AGE_SPARK_C2] = now_mono_ms();
    } else if (did == 0x58B3 && plen >= 2) { t->spark_c[2] = rd_u16_be(p) * 0.001;
        t->acquired_ms[AGE_SPARK_C3] = now_mono_ms();
    } else if (did == 0x58B6 && plen >= 2) { t->spark_c[3] = rd_u16_be(p) * 0.001;
        t->acquired_ms[AGE_SPARK_C4] = now_mono_ms();
    } else if (did == 0x58B2 && plen >= 2) { t->spark_c[4] = rd_u16_be(p) * 0.001;
        t->acquired_ms[AGE_SPARK_C5] = now_mono_ms();
    } else if (did == 0x58B4 && plen >= 2) { t->spark_c[5] = rd_u16_be(p) * 0.001;
        t->acquired_ms[AGE_SPARK_C6] = now_mono_ms();
    } else if (did == 0x4AAA && plen >= 2) { t->oil_pwm_pct = rd_u16_be(p) * 0.00152588;
        t->acquired_ms[AGE_OIL_PWM] = now_mono_ms();
    } else if (did == 0x58EA && plen >= 1) { t->wpump_rpm = p[0];
        t->acquired_ms[AGE_WPUMP_RPM] = now_mono_ms();
    } else if (did == 0x58EC && plen >= 1) { t->wpump_temp_c = (double)p[0] - 50.0;
        t->acquired_ms[AGE_WPUMP_TEMP] = now_mono_ms();
    } else if (did == 0x4ABC && plen >= 2) { t->maf_kgh = rd_u16_be(p) * 0.1;
        t->acquired_ms[AGE_MAF] = now_mono_ms();
    } else if (did == 0x5916 && plen >= 1 && p[0] <= 200) {
        t->batt_soc_pct = (int)llround((double)p[0] * 0.5);
        t->batt_soc_ok = 1;
        t->acquired_ms[AGE_BATT_SOC] = now_mono_ms();
    }
}

static void apply_egs_did(telemetry_t *t, uint16_t did, const uint8_t *p, size_t plen) {
    if (did == 0xDA12 && plen >= 2) {
        double v = (double)rd_u16_be(p) - 48.0;
        if (v >= -40.0 && v <= 200.0) {
            t->atf_temp_c = v;
            t->atf_valid = 1;
            t->acquired_ms[AGE_ATF_TEMP] = now_mono_ms();
            if (v > t->atf_max_c) t->atf_max_c = v;
        }
    } else if (did == 0xDA22 && plen >= 2) {
        t->tcc_state = rd_u16_be(p);
        t->acquired_ms[AGE_TCC] = now_mono_ms();
    } else if (did == 0xDA2E && plen >= 2) {
        int raw = rd_u16_be(p);
        t->egs_gear = (raw <= 8 || raw == 10) ? raw : -1;
        t->acquired_ms[AGE_EGS_GEAR] = t->egs_gear < 0 ? 0 : now_mono_ms();
    } else if (did == 0xDA2A && plen >= 4) {
        t->egs_in_rpm = rd_u16_be(p);
        t->acquired_ms[AGE_EGS_RPM] = now_mono_ms();
        t->egs_out_rpm = rd_u16_be(p + 2);
    } else if (did == 0x413A && plen >= 10) {
        for (int i = 0; i < 5; i++) t->clutch_p[i] = rd_i16_be(p + i * 2);
        t->acquired_ms[AGE_CLUTCH_PRESSURE] = now_mono_ms();
        t->clutch_valid = 1;
    } else if (did == 0x4140 && plen >= 10) {
        for (int i = 0; i < 5; i++) t->clutch_t[i] = rd_i16_be(p + i * 2);
        t->acquired_ms[AGE_CLUTCH_TIME] = now_mono_ms();
        t->clutch_valid = 1;
    }
}

/* ============================================================================
 * USB Mount Detection, statvfs, Dashcam Auto-Rotation (>=95%) & CSV Writer
 * ============================================================================ */

static FILE *g_csv_fp = NULL;
static char g_csv_fullpath[512] = "";
static char g_csv_io_buf[8192];
static int64_t g_last_usb_check_ms = 0;
static int64_t g_last_csv_flush_ms = 0;
static int64_t g_last_csv_fsync_ms = 0;
static int64_t g_csv_wait_start_ms = 0;
static int g_csv_fallback_named = 0;
static int g_session_seq = 0;
static char g_last_logged_dtc[256] = "";
static int g_dtc_logged_once = 0;

static int find_usb_mount(char *out, size_t out_sz) {
    if (g_usb_override[0] != '\0') {
        struct stat st;
        if (stat(g_usb_override, &st) == 0 && S_ISDIR(st.st_mode)) {
            snprintf(out, out_sz, "%s", g_usb_override);
            return 1;
        }
        return 0;
    }
    FILE *fp = fopen("/proc/mounts", "r");
    if (!fp) return 0;
    char line[512];
    int found = 0;
    while (fgets(line, sizeof(line), fp)) {
        char dev[128], mnt[120];
        if (sscanf(line, "%127s %119s", dev, mnt) == 2) {
            if (strncmp(mnt, "/mnt/usb/", 9) == 0) {
                struct stat st;
                if (stat(mnt, &st) == 0 && S_ISDIR(st.st_mode)) {
                    snprintf(out, out_sz, "%s", mnt);
                    found = 1;
                    break;
                }
            }
        }
    }
    fclose(fp);
    return found;
}

typedef struct {
    char path[512];
    time_t mtime;
} log_entry_t;

static int cmp_log_oldest(const void *a, const void *b) {
    const log_entry_t *la = (const log_entry_t *)a;
    const log_entry_t *lb = (const log_entry_t *)b;
    if (la->mtime != lb->mtime) return (la->mtime < lb->mtime) ? -1 : 1;
    return strcmp(la->path, lb->path);
}

static int query_usb_usage(const char *usb_dir, double *pct_out, double *free_gb_out, double *tot_gb_out) {
    struct statvfs sv;
    if (statvfs(usb_dir, &sv) != 0 || sv.f_blocks == 0) return 0;
    double bsize = (double)(sv.f_frsize ? sv.f_frsize : sv.f_bsize);
    double total = (double)sv.f_blocks * bsize;
    double avail = (double)sv.f_bavail * bsize;
    if (total <= 0.0) return 0;
    double used_pct = ((total - avail) / total) * 100.0;
    if (used_pct < 0.0) used_pct = 0.0;
    if (used_pct > 100.0) used_pct = 100.0;
    *pct_out = used_pct;
    *free_gb_out = avail / (1024.0 * 1024.0 * 1024.0);
    *tot_gb_out  = total / (1024.0 * 1024.0 * 1024.0);
    return 1;
}

/* Rotate oldest f10_*.csv inside <usb_dir>/bmw-logs when USB >= g_rot_high_pct */
static int rotate_usb_logs_if_needed(const char *usb_dir, const char *active_fullpath,
                                     double *pct_io, double *free_gb_io, double *tot_gb_io) {
    if (*pct_io < g_rot_high_pct) return 0;
    char log_dir[200];
    snprintf(log_dir, sizeof(log_dir), "%s/bmw-logs", usb_dir);
    DIR *dp = opendir(log_dir);
    if (!dp) return 0;

    log_entry_t *list = (log_entry_t *)calloc(256, sizeof(log_entry_t));
    if (!list) {
        closedir(dp);
        return 0;
    }
    size_t cnt = 0;
    struct dirent *de;
    while ((de = readdir(dp)) != NULL && cnt < 256) {
        if (strncmp(de->d_name, "f10_", 4) != 0) continue;
        size_t nlen = strlen(de->d_name);
        if (nlen < 9 || strcmp(de->d_name + nlen - 4, ".csv") != 0) continue;
        char fp[512];
        int fn = snprintf(fp, sizeof(fp), "%s/%s", log_dir, de->d_name);
        if (fn <= 0 || (size_t)fn >= sizeof(fp)) continue;
        if (active_fullpath[0] != '\0' && strcmp(fp, active_fullpath) == 0) continue;
        struct stat st;
        if (stat(fp, &st) == 0 && S_ISREG(st.st_mode)) {
            snprintf(list[cnt].path, sizeof(list[cnt].path), "%s", fp);
            list[cnt].mtime = st.st_mtime;
            cnt++;
        }
    }
    closedir(dp);

    if (cnt == 0) {
        free(list);
        return 0;
    }
    qsort(list, cnt, sizeof(log_entry_t), cmp_log_oldest);

    int deleted = 0;
    for (size_t i = 0; i < cnt && *pct_io >= g_rot_low_pct; i++) {
        if (unlink(list[i].path) == 0) {
            deleted++;
            query_usb_usage(usb_dir, pct_io, free_gb_io, tot_gb_io);
        }
    }
    free(list);
    return deleted;
}

/* Poller thread only. Keep the serialized sample, including its original
 * timestamp, until fsync acknowledges it. A failed sync has ambiguous
 * durability: the next segment may repeat the previous uncommitted tail.
 * Prefer duplicates (identical CSV records) to silently losing samples. */
#define CSV_CAPACITY 2048U
#define CSV_WINDOW_MS 90000LL
typedef struct {
    int64_t mono_ms;
    char line[2560];
} csv_row_t;

static csv_row_t csv_ring[CSV_CAPACITY];
static unsigned csv_head, csv_count, csv_staged, csv_dropped;

static int auxiliary_valid(const telemetry_t *t, int i, int64_t now) {
    int64_t stamp = t->acquired_ms[AGE_IBS_CURRENT + i];
    /* The OBD thread can stamp a reading while the sampler waits for g_lock. */
    return t->dme_ok && stamp > 0 && now - stamp <= 30000;
}

/* The single-DID fallback may update the two inputs at different times. */
static int boost_pair_valid(const telemetry_t *t, int64_t now) {
    int64_t stamp = t->boost_block_ms;
    return t->dme_ok && stamp > 0 && now - stamp <= 250 &&
           t->acquired_ms[DID_BOOST_PRE] == stamp && t->acquired_ms[DID_BOOST_TGT] == stamp &&
           t->boost_pre_tb_hpa > 0 && t->boost_tgt_hpa > 0 &&
           t->boost_pre_tb_hpa < UINT16_MAX * 0.078125 && t->boost_tgt_hpa < UINT16_MAX * 0.0390625;
}

static void csv_enqueue(int64_t now_ms, const telemetry_t *sample) {
    unsigned before = csv_dropped;
    while (csv_count && (csv_count >= CSV_CAPACITY ||
                         now_ms - csv_ring[csv_head].mono_ms > CSV_WINDOW_MS)) {
        csv_head = (csv_head + 1) % CSV_CAPACITY;
        csv_count--;
        if (csv_staged) csv_staged--;
        csv_dropped++;
    }
    csv_row_t *row = &csv_ring[(csv_head + csv_count) % CSV_CAPACITY];
    row->mono_ms = now_ms;
    int written = snprintf(row->line, sizeof(row->line),
        "%lld,%s,%d,%d,%.1f,%d,%s,%s,"
        "%.2f,%.2f,%.1f,%.2f,%.1f,"
        "%.3f,%.3f,%.3f,%.1f,%.2f,"
        "%.2f,%.2f,%.2f,"
        "%.3f,%.3f,%.1f,%d,"
        "%.2f,%.2f,%.3f,%.4f,%.4f,%.2f,%.4f,%.4f,"
        "%.1f,%.2f,%.1f,%.3f,%d,%.1f,"
        "%d,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,"
        "%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,"
        "%d,%d,%d,%d,%d,%d,%d,"
        "%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,"
        "%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,"
        "%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,"
        "%d,%d,%d,%d,"
        "%d,%d,%d,%d,%d,"
        "%d,%d,%d,%d,%d,%d,%d,%d,%s,%d,%d,%d",
        (long long)now_epoch_ms(), sample->mcu_rtc[0] ? sample->mcu_rtc : "-",
        sample->dme_ok, sample->egs_ok,
        safe_f(sample->rpm, 0), sample->mcu_speed_kmh,
        sample->mcu_gear[0] ? sample->mcu_gear : "-",
        sample->mcu_mode[0] ? sample->mcu_mode : "-",
        safe_f(sample->oil_temp_c, 0), safe_f(sample->coolant_c, 0),
        sample->atf_valid ? safe_f(sample->atf_temp_c, 0) : -99.0,
        safe_f(sample->iat_c, 0), safe_f(sample->mcu_out_temp_c, 0),
        safe_f(sample->boost_bar, 0), safe_f(sample->boost_tgt_bar, 0),
        safe_f(sample->map_bar, 0), safe_f(sample->ambient_hpa, 0), safe_f(sample->wgdc_pct, 0),
        safe_f(sample->throttle_pct, 0), safe_f(sample->throttle_req_pct, 0), safe_f(sample->pedal_pct, 0),
        safe_f(sample->oil_press_bar, 0), safe_f(sample->oil_press_tgt_bar, 0),
        safe_f(sample->oil_pwm_pct, 0), sample->mcu_oil_press_pct,
        safe_f(sample->hpfp_bar, 0), safe_f(sample->hpfp_tgt_bar, 0), safe_f(sample->lpfp_bar, 0),
        safe_f(sample->lambda_act, 0), safe_f(sample->lambda_tgt, 0), safe_f(sample->afr_act, 0),
        safe_f(sample->stft, 0), safe_f(sample->ltft, 0),
        safe_f(sample->torque_nm, 0), safe_f(sample->rel_load_pct, 0), safe_f(sample->maf_kgh, 0),
        safe_f(sample->batt_v, 0), sample->wpump_rpm, safe_f(sample->wpump_temp_c, 0),
        sample->knock_flag,
        safe_f(sample->timing_c[0], 0), safe_f(sample->timing_c[1], 0), safe_f(sample->timing_c[2], 0),
        safe_f(sample->timing_c[3], 0), safe_f(sample->timing_c[4], 0), safe_f(sample->timing_c[5], 0),
        safe_f(sample->corr_inst[0], 0), safe_f(sample->corr_inst[1], 0), safe_f(sample->corr_inst[2], 0),
        safe_f(sample->corr_inst[3], 0), safe_f(sample->corr_inst[4], 0), safe_f(sample->corr_inst[5], 0),
        sample->misf_c[0], sample->misf_c[1], sample->misf_c[2],
        sample->misf_c[3], sample->misf_c[4], sample->misf_c[5], sample->misf_tot,
        safe_f(sample->rough_c[0], 0), safe_f(sample->rough_c[1], 0), safe_f(sample->rough_c[2], 0),
        safe_f(sample->rough_c[3], 0), safe_f(sample->rough_c[4], 0), safe_f(sample->rough_c[5], 0),
        safe_f(sample->spark_c[0], 0), safe_f(sample->spark_c[1], 0), safe_f(sample->spark_c[2], 0),
        safe_f(sample->spark_c[3], 0), safe_f(sample->spark_c[4], 0), safe_f(sample->spark_c[5], 0),
        safe_f(sample->kref_c[0], 0), safe_f(sample->kref_c[1], 0), safe_f(sample->kref_c[2], 0),
        safe_f(sample->kref_c[3], 0), safe_f(sample->kref_c[4], 0), safe_f(sample->kref_c[5], 0),
        sample->egs_gear, sample->tcc_state, sample->egs_in_rpm, sample->egs_out_rpm,
        sample->clutch_p[0], sample->clutch_p[1], sample->clutch_p[2], sample->clutch_p[3], sample->clutch_p[4],
        sample->clutch_t[0], sample->clutch_t[1], sample->clutch_t[2], sample->clutch_t[3], sample->clutch_t[4],
        sample->mcu_fuel_pct, sample->mcu_odo_km,
        sample->dtc_ok ? sample->dtc_cnt : -1,
        (sample->dtc_ok && sample->dtc_csv[0]) ? sample->dtc_csv : "-",
        sample->batt_soc_ok ? sample->batt_soc_pct : -1,
        sample->batt_soh_ok ? sample->batt_soh_pct : -1,
        sample->acquired_ms[AGE_CLUSTER_RPM] && now_ms - sample->acquired_ms[AGE_CLUSTER_RPM] <= 500 ? sample->cluster_rpm : -1);

    for (int i = 0; i < AGE_COUNT && written >= 0 && (size_t)written < sizeof(row->line); i++) {
        int64_t stamp = sample->acquired_ms[i];
        if ((i >= AGE_IBS_CURRENT && !auxiliary_valid(sample, i - AGE_IBS_CURRENT, now_ms)) ||
            (i == AGE_EGS_GEAR && sample->egs_gear < 0) ||
            (i == AGE_DME_DTC && !sample->dtc_ok) ||
            (i == AGE_BATT_SOC && !sample->batt_soc_ok) ||
            (i == AGE_BATT_SOH && !sample->batt_soh_ok)) stamp = 0;
        /* MCU data can arrive while the sampling thread waits for g_lock. */
        int64_t age = !stamp ? -1 : (now_ms > stamp ? now_ms - stamp : 0);
        int n = snprintf(row->line + written, sizeof(row->line) - written,
                         ",%lld", (long long)age);
        written = n < 0 ? -1 : written + n;
    }
    for (int i = 0; i <= AUX_COUNT && written >= 0 && (size_t)written < sizeof(row->line); i++) {
        int delta = i == AUX_COUNT;
        int valid = delta ? boost_pair_valid(sample, now_ms) : auxiliary_valid(sample, i, now_ms);
        double value = delta ? sample->boost_bar - sample->boost_tgt_bar : sample->auxiliary[i];
        const char *suffix = delta ? "\n" : "";
        int n = valid ? snprintf(row->line + written, sizeof(row->line) - written, ",%.3f%s", value, suffix)
                      : snprintf(row->line + written, sizeof(row->line) - written, ",%s", suffix);
        written = n < 0 ? -1 : written + n;
    }
    if (written < 0 || (size_t)written >= sizeof(row->line)) {
        csv_dropped++;
    } else {
        csv_count++;
    }
    if (before != csv_dropped && (!before || before / 100 != csv_dropped / 100))
        fprintf(stderr, "[obd] csv dropped=%u pending=%u\n", csv_dropped, csv_count);
}

static int csv_sync(void) {
    if (ferror(g_csv_fp) || fflush(g_csv_fp) != 0 || fsync(fileno(g_csv_fp)) != 0) return 0;
    csv_head = (csv_head + csv_staged) % CSV_CAPACITY;
    csv_count -= csv_staged;
    csv_staged = 0;
    return 1;
}

static void csv_close(void) {
    if (g_csv_fp) {
        if (csv_staged && !csv_sync())
            fprintf(stderr, "[obd] csv sync failed, retaining %u rows\n", csv_count);
        if (fclose(g_csv_fp) != 0) perror("[obd] csv close");
        g_csv_fp = NULL;
        csv_staged = 0;
    }
    g_csv_fullpath[0] = '\0';
    g_csv_wait_start_ms = 0;
    g_csv_fallback_named = 0;
    g_dtc_logged_once = 0;
    g_last_logged_dtc[0] = '\0';
}

static int64_t csv_retry_ms;

static void csv_io_error(int64_t now_ms) {
    fprintf(stderr, "[obd] csv I/O failed (%s), retaining %u rows\n", strerror(errno), csv_count);
    csv_retry_ms = now_ms + 1000; /* Avoid creating a new file every poll on failing media. */
    csv_staged = 0; /* A second sync after an I/O failure cannot prove durability. */
    csv_close();
    pthread_mutex_lock(&g_lock);
    g_tel.csv_active = 0;
    g_tel.usb_mounted = 0;
    pthread_mutex_unlock(&g_lock);
    g_last_usb_check_ms = 0;
}

static int parse_mcu_rtc(const char *mcu_rtc,
                         int *year_out, int *mon_out, int *day_out,
                         int *hh_out, int *mm_out, int *ss_out) {
    if (!mcu_rtc || !*mcu_rtc) return 0;
    char digits[32];
    size_t k = 0;
    for (size_t i = 0; mcu_rtc[i] && k < sizeof(digits) - 1; i++) {
        if (isdigit((unsigned char)mcu_rtc[i])) {
            digits[k++] = mcu_rtc[i];
        }
    }
    digits[k] = '\0';

    int y = 0, mo = 0, d = 0, hh = 0, mm = 0, ss = 0;
    if (k >= 12) {
        y  = (digits[0] - '0') * 1000 + (digits[1] - '0') * 100 +
             (digits[2] - '0') * 10   + (digits[3] - '0');
        mo = (digits[4] - '0') * 10   + (digits[5] - '0');
        d  = (digits[6] - '0') * 10   + (digits[7] - '0');
        hh = (digits[8] - '0') * 10   + (digits[9] - '0');
        mm = (digits[10] - '0') * 10  + (digits[11] - '0');
        if (k >= 14) {
            ss = (digits[12] - '0') * 10 + (digits[13] - '0');
        }
    } else if (k == 4 || k == 6) {
        hh = (digits[0] - '0') * 10 + (digits[1] - '0');
        mm = (digits[2] - '0') * 10 + (digits[3] - '0');
        if (k == 6) {
            ss = (digits[4] - '0') * 10 + (digits[5] - '0');
        }
    } else {
        return 0;
    }

    if (hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59) return 0;
    if (y >= 2024 && y <= 2099 && mo >= 1 && mo <= 12 && d >= 1 && d <= 31) {
        *year_out = y; *mon_out = mo; *day_out = d;
    } else {
        *year_out = 0; *mon_out = 0; *day_out = 0;
    }
    *hh_out = hh; *mm_out = mm; *ss_out = ss;
    return 1;
}

static int has_real_rtc(const char *mcu_rtc) {
    if (!g_sim_rtc_1970) {
        time_t now = time(NULL);
        struct tm tm_now;
        localtime_r(&now, &tm_now);
        if (tm_now.tm_year + 1900 >= 2024) return 1;
    }
    int y = 0, mo = 0, d = 0, hh = 0, mm = 0, ss = 0;
    return parse_mcu_rtc(mcu_rtc, &y, &mo, &d, &hh, &mm, &ss);
}

static int csv_stem_exists(const char *log_dir, const char *stem) {
    if (!log_dir || !log_dir[0]) return 0;
    char cand[512];
    int n = snprintf(cand, sizeof(cand), "%.255s/%.127s.csv", log_dir, stem);
    if (n <= 0 || (size_t)n >= sizeof(cand)) return 0;
    return access(cand, F_OK) == 0;
}

static void make_session_stem(char *stem, size_t sz, const char *mcu_rtc,
                              const char *log_dir, int *is_fallback_out) {
    if (is_fallback_out) *is_fallback_out = 0;

    int y = 0, mo = 0, d = 0, hh = 0, mm = 0, ss = 0;
    int have_sys_date = 0;
    if (!g_sim_rtc_1970) {
        time_t now = time(NULL);
        struct tm tm_now;
        localtime_r(&now, &tm_now);
        if (tm_now.tm_year + 1900 >= 2024) {
            have_sys_date = 1;
            y  = tm_now.tm_year + 1900;
            mo = tm_now.tm_mon + 1;
            d  = tm_now.tm_mday;
            hh = tm_now.tm_hour;
            mm = tm_now.tm_min;
            ss = tm_now.tm_sec;
        }
    }
    int have_mcu_rtc = have_sys_date ? 0 : parse_mcu_rtc(mcu_rtc, &y, &mo, &d, &hh, &mm, &ss);

    if (have_sys_date || (have_mcu_rtc && y >= 2024)) {
        snprintf(stem, sz, "f10_%04d%02d%02d_%02d%02d%02d", y, mo, d, hh, mm, ss);
        if (!csv_stem_exists(log_dir, stem)) return;
        for (int seq = 2; seq <= 99; seq++) {
            snprintf(stem, sz, "f10_%04d%02d%02d_%02d%02d%02d_%02d", y, mo, d, hh, mm, ss, seq);
            if (!csv_stem_exists(log_dir, stem)) return;
        }
        return;
    }

    if (have_mcu_rtc) {
        for (int seq = 1; seq <= 99; seq++) {
            snprintf(stem, sz, "f10_%02d%02d%02d_s%02d", hh, mm, ss, seq);
            if (!csv_stem_exists(log_dir, stem)) {
                if (seq > g_session_seq) g_session_seq = seq;
                return;
            }
        }
        g_session_seq++;
        snprintf(stem, sz, "f10_%02d%02d%02d_s%02d", hh, mm, ss, g_session_seq);
        return;
    }

    if (is_fallback_out) *is_fallback_out = 1;
    long long mono_s = (long long)(now_mono_ms() / 1000LL);
    for (int attempt = 0; attempt < 99; attempt++) {
        g_session_seq++;
        snprintf(stem, sz, "f10_sess_%lld_%02d", mono_s, g_session_seq);
        if (!csv_stem_exists(log_dir, stem)) return;
    }
}

static void maybe_rename_fallback_csv(const telemetry_t *snap, int64_t now_ms) {
    if (!g_csv_fp || !g_csv_fallback_named) return;
    if (!has_real_rtc(snap->mcu_rtc)) return;
    if (snap->csv_rows > RTC_RENAME_MAX_ROWS || (now_ms - snap->csv_start_ms) > RTC_RENAME_MAX_MS) {
        g_csv_fallback_named = 0;
        return;
    }

    char log_dir[200];
    snprintf(log_dir, sizeof(log_dir), "%s/bmw-logs", snap->usb_path);
    char new_stem[64];
    int still_fb = 1;
    make_session_stem(new_stem, sizeof(new_stem), snap->mcu_rtc, log_dir, &still_fb);
    if (still_fb) return;

    char new_fullpath[512];
    snprintf(new_fullpath, sizeof(new_fullpath), "%s/%s.csv", log_dir, new_stem);

    if (!csv_sync()) {
        csv_io_error(now_ms);
        return;
    }
    if (fclose(g_csv_fp) != 0) perror("[obd] csv rename close");
    g_csv_fp = NULL;

    if (rename(g_csv_fullpath, new_fullpath) == 0) {
        snprintf(g_csv_fullpath, sizeof(g_csv_fullpath), "%s", new_fullpath);
        pthread_mutex_lock(&g_lock);
        snprintf(g_tel.csv_name, sizeof(g_tel.csv_name), "%s", new_stem);
        pthread_mutex_unlock(&g_lock);
    }

    g_csv_fp = fopen(g_csv_fullpath, "a");
    if (!g_csv_fp) {
        g_csv_fullpath[0] = '\0';
        g_csv_fallback_named = 0;
        pthread_mutex_lock(&g_lock);
        g_tel.csv_active = 0;
        pthread_mutex_unlock(&g_lock);
        return;
    }
    setvbuf(g_csv_fp, g_csv_io_buf, _IOFBF, sizeof(g_csv_io_buf));
    g_csv_fallback_named = 0;
}

static void log_dme_dtc_if_changed(const telemetry_t *snap) {
    if (!snap->usb_mounted || snap->csv_full_stop || snap->usb_path[0] == '\0') return;
    if (!snap->dtc_ok) return;
    if (g_dtc_logged_once && strcmp(g_last_logged_dtc, snap->dtc_detail) == 0) return;

    char log_dir[200];
    char dtc_path[256];
    snprintf(log_dir, sizeof(log_dir), "%s/bmw-logs", snap->usb_path);
    mkdir(log_dir, 0755);
    snprintf(dtc_path, sizeof(dtc_path), "%s/dme_dtc.log", log_dir);

    FILE *fp = fopen(dtc_path, "a");
    if (!fp) return;

    time_t now_t = time(NULL);
    struct tm tm_now;
    char ts_str[80];
    if (localtime_r(&now_t, &tm_now) && tm_now.tm_year + 1900 >= 2024) {
        snprintf(ts_str, sizeof(ts_str), "%04d-%02d-%02d %02d:%02d:%02d",
                 tm_now.tm_year + 1900, tm_now.tm_mon + 1, tm_now.tm_mday,
                 tm_now.tm_hour, tm_now.tm_min, tm_now.tm_sec);
    } else if (snap->mcu_rtc[0] != '\0') {
        snprintf(ts_str, sizeof(ts_str), "rtc=%s", snap->mcu_rtc);
    } else {
        snprintf(ts_str, sizeof(ts_str), "ep=%lld", (long long)now_epoch_ms());
    }

    int rc = fprintf(fp, "%s | sess=%s | rpm=%.0f | oil=%.1fC | cnt=%d | active=%d | %s\n",
                     ts_str,
                     snap->csv_name[0] ? snap->csv_name : "-",
                     safe_f(snap->rpm, 0),
                     safe_f(snap->oil_temp_c, 0),
                     snap->dtc_cnt,
                     snap->dtc_active_cnt,
                     snap->dtc_detail[0] ? snap->dtc_detail : "NONE");
    if (rc > 0 && fflush(fp) == 0) {
        fsync(fileno(fp));
        snprintf(g_last_logged_dtc, sizeof(g_last_logged_dtc), "%s", snap->dtc_detail);
        g_dtc_logged_once = 1;
    }
    fclose(fp);
}

static int csv_stream_matches_path(void) {
    struct stat stream, current;
    return fstat(fileno(g_csv_fp), &stream) == 0 &&
           stat(g_csv_fullpath, &current) == 0 &&
           stream.st_dev == current.st_dev && stream.st_ino == current.st_ino;
}

static void csv_service(int64_t now_ms, int write_row) {
    char usb_dir[128] = "";
    int do_stat = (now_ms - g_last_usb_check_ms >= 2000) || !g_csv_fp;
    /* A replacement at the same path can happen between mount scans. */
    int replaced = g_csv_fp && (write_row || do_stat) && !csv_stream_matches_path();
    if (do_stat || replaced) {
        g_last_usb_check_ms = now_ms;
        int mounted = find_usb_mount(usb_dir, sizeof(usb_dir));
        double pct = 0.0, free_gb = 0.0, tot_gb = 0.0;
        if (!mounted || !query_usb_usage(usb_dir, &pct, &free_gb, &tot_gb)) {
            csv_staged = 0; /* The original mount may no longer be reachable. */
            csv_close();
            pthread_mutex_lock(&g_lock);
            g_tel.usb_mounted = 0;
            g_tel.csv_active = 0;
            g_tel.csv_full_stop = 0;
            g_tel.usb_path[0] = '\0';
            g_tel.csv_name[0] = '\0';
            g_tel.csv_elapsed_sec = 0;
            pthread_mutex_unlock(&g_lock);
            return;
        } else {
            /* The poller is the sole writer of usb_path. A still-writable
             * descriptor is not evidence that it belongs to this volume. */
            if (g_csv_fp && (replaced || strcmp(usb_dir, g_tel.usb_path) != 0)) {
                fprintf(stderr, "[obd] csv volume changed, replaying %u rows\n", csv_count);
                csv_staged = 0;
                csv_close();
                pthread_mutex_lock(&g_lock);
                g_tel.csv_active = 0;
                g_tel.csv_name[0] = '\0';
                g_tel.csv_elapsed_sec = 0;
                pthread_mutex_unlock(&g_lock);
            }
            int rot = rotate_usb_logs_if_needed(usb_dir, g_csv_fullpath, &pct, &free_gb, &tot_gb);
            pthread_mutex_lock(&g_lock);
            g_tel.usb_mounted = 1;
            g_tel.usb_pct = pct;
            g_tel.usb_free_gb = free_gb;
            g_tel.usb_total_gb = tot_gb;
            g_tel.usb_rotated_cnt += rot;
            snprintf(g_tel.usb_path, sizeof(g_tel.usb_path), "%s", usb_dir);
            g_tel.csv_full_stop = (pct >= USB_HARD_STOP_PCT) ? 1 : 0;
            pthread_mutex_unlock(&g_lock);
            if (pct >= USB_HARD_STOP_PCT && g_csv_fp) {
                csv_close();
                pthread_mutex_lock(&g_lock);
                g_tel.csv_active = 0;
                pthread_mutex_unlock(&g_lock);
                return;
            }
            if (!g_csv_fp && pct < USB_HARD_STOP_PCT && g_csv_wait_start_ms == 0) {
                g_csv_wait_start_ms = now_ms;
            }
        }
    }

    if ((!write_row && !csv_count) || now_ms < csv_retry_ms) return;

    telemetry_t snap;
    pthread_mutex_lock(&g_lock);
    snap = g_tel;
    pthread_mutex_unlock(&g_lock);

    if (!snap.usb_mounted || snap.csv_full_stop || snap.usb_path[0] == '\0') return;

    if (!g_csv_fp) {
        if (g_csv_wait_start_ms == 0) {
            g_csv_wait_start_ms = now_ms;
        }
        if (!has_real_rtc(snap.mcu_rtc) && (now_ms - g_csv_wait_start_ms) < RTC_WAIT_MS) {
            return;
        }

        char log_dir[200];
        snprintf(log_dir, sizeof(log_dir), "%s/bmw-logs", snap.usb_path);
        if (mkdir(log_dir, 0755) != 0 && errno != EEXIST) {
            csv_io_error(now_ms);
            return;
        }
        char stem[64];
        int is_fb = 0;
        make_session_stem(stem, sizeof(stem), snap.mcu_rtc, log_dir, &is_fb);
        snprintf(g_csv_fullpath, sizeof(g_csv_fullpath), "%s/%s.csv", log_dir, stem);
        g_csv_fp = fopen(g_csv_fullpath, "wx");
        if (!g_csv_fp) {
            csv_io_error(now_ms);
            return;
        }
        setvbuf(g_csv_fp, g_csv_io_buf, _IOFBF, sizeof(g_csv_io_buf));
        int hdr_written = fprintf(g_csv_fp,
                "ts_ms,rtc,dme_ok,egs_ok,rpm,speed_kmh,gear,drive_mode,"
                "oil_temp_c,coolant_c,atf_temp_c,iat_c,out_temp_c,"
                "boost_bar,boost_tgt_bar,map_bar,ambient_hpa,wgdc_pct,"
                "throttle_pct,throttle_req_pct,pedal_pct,"
                "oil_press_bar,oil_press_tgt_bar,oil_pwm_pct,mcu_oil_press_pct,"
                "hpfp_bar,hpfp_tgt_bar,lpfp_bar,lambda_act,lambda_tgt,afr,stft,ltft,"
                "torque_nm,rel_load_pct,maf_kgh,batt_v,wpump_rpm,wpump_temp_c,"
                "knock_flag,tim_c1,tim_c2,tim_c3,tim_c4,tim_c5,tim_c6,"
                "corr_c1,corr_c2,corr_c3,corr_c4,corr_c5,corr_c6,"
                "misf_c1,misf_c2,misf_c3,misf_c4,misf_c5,misf_c6,misf_tot,"
                "rough_c1,rough_c2,rough_c3,rough_c4,rough_c5,rough_c6,"
                "spark_c1,spark_c2,spark_c3,spark_c4,spark_c5,spark_c6,"
                "kref_c1,kref_c2,kref_c3,kref_c4,kref_c5,kref_c6,"
                "egs_gear,tcc,egs_in_rpm,egs_out_rpm,"
                "cl_a_mbar,cl_b_mbar,cl_c_mbar,cl_d_mbar,cl_e_mbar,"
                "cl_a_ms,cl_b_ms,cl_c_ms,cl_d_ms,cl_e_ms,fuel_pct,odo_km,dme_dtc_cnt,dme_dtc,batt_soc_pct,batt_soh_pct,cluster_rpm");
        for (int i = 0; i < AGE_COUNT && hdr_written >= 0; i++)
            hdr_written = fprintf(g_csv_fp, ",%s_age_ms", age_names[i]);
        if (hdr_written >= 0)
            hdr_written = fprintf(g_csv_fp, ",ibs_current_a,ibs_temp_c,wpump_target_raw,wpump_current_a,boost_delta_bar\n");
        if (hdr_written < 0 || !csv_sync()) {
            csv_io_error(now_ms);
            return;
        }
        g_csv_fallback_named = is_fb;
        g_last_csv_flush_ms = now_ms;
        g_last_csv_fsync_ms = now_ms;
        pthread_mutex_lock(&g_lock);
        g_tel.csv_active = 1;
        g_tel.csv_rows = 0;
        g_tel.csv_start_ms = now_ms;
        g_tel.csv_elapsed_sec = 0;
        snprintf(g_tel.csv_name, sizeof(g_tel.csv_name), "%s", stem);
        pthread_mutex_unlock(&g_lock);
    } else if (g_csv_fallback_named) {
        maybe_rename_fallback_csv(&snap, now_ms);
        if (!g_csv_fp) return;
    }

    unsigned sent = 0;
    while (csv_staged < csv_count) {
        const csv_row_t *row = &csv_ring[(csv_head + csv_staged) % CSV_CAPACITY];
        if (fputs(row->line, g_csv_fp) == EOF) {
            csv_io_error(now_ms);
            return;
        }
        csv_staged++;
        sent++;
    }

    /* Commit replay immediately. Retain the normal sync interval on steady writes. */
    if ((!write_row && sent) || sent > 1 || now_ms - g_last_csv_fsync_ms >= CSV_FSYNC_MS) {
        if (!csv_sync()) {
            csv_io_error(now_ms);
            return;
        }
        if (sent > 1) fprintf(stderr, "[obd] csv recovered=%u dropped=%u\n", sent - 1, csv_dropped);
        g_last_csv_flush_ms = g_last_csv_fsync_ms = now_ms;
    } else if (now_ms - g_last_csv_flush_ms >= CSV_FLUSH_MS) {
        if (fflush(g_csv_fp) != 0) {
            csv_io_error(now_ms);
            return;
        }
        g_last_csv_flush_ms = now_ms;
    }
    log_dme_dtc_if_changed(&snap);

    pthread_mutex_lock(&g_lock);
    g_tel.csv_rows += sent;
    g_tel.csv_elapsed_sec = (int)((now_ms - g_tel.csv_start_ms) / 1000LL);
    pthread_mutex_unlock(&g_lock);
}

static void usb_tick_and_log(int64_t now_ms, int write_row) {
    if (write_row) {
        pthread_mutex_lock(&g_lock);
        telemetry_t sample = g_tel;
        pthread_mutex_unlock(&g_lock);
        csv_enqueue(now_ms, &sample);
    }
    csv_service(now_ms, write_row);
    pthread_mutex_lock(&g_lock);
    g_tel.csv_pending = csv_count;
    g_tel.csv_dropped = csv_dropped;
    pthread_mutex_unlock(&g_lock);
}

/* ============================================================================
 * OBD Poller Thread
 * ============================================================================ */

static int define_dme_block(int fd) {
    uint8_t resp[256];
    size_t rlen = 0;

    /* 1. Clear slot 0xF300 (RAM volatile) */
    uint8_t clr[4] = { 0x2C, 0x03, 0xF3, 0x00 };
    thor_uds_req(fd, 0x12, clr, sizeof(clr), resp, sizeof(resp), &rlen, 600);

    /* 2. Define Chunk 1 (20 proven core DIDs) */
    uint8_t req1[4 + CHUNK1_COUNT * 4];
    req1[0] = 0x2C; req1[1] = 0x01; req1[2] = 0xF3; req1[3] = 0x00;
    for (int i = 0; i < CHUNK1_COUNT; i++) {
        req1[4 + i * 4 + 0] = (uint8_t)(g_fast_dids[i].did >> 8);
        req1[4 + i * 4 + 1] = (uint8_t)(g_fast_dids[i].did & 0xFF);
        req1[4 + i * 4 + 2] = 0x01;
        req1[4 + i * 4 + 3] = g_fast_dids[i].len;
    }
    int rc = thor_uds_req(fd, 0x12, req1, sizeof(req1), resp, sizeof(resp), &rlen, 1000);
    if (rc != 1 || rlen < 1 || resp[0] != 0x6C) {
        return 0;
    }

    /* 3. Define Chunk 2 (18 extended DIDs: 6-cyl timing + 6-cyl misfires + LPFP/STFT/LTFT/Torque) */
    int c2_cnt = FAST_DID_COUNT - CHUNK1_COUNT;
    uint8_t req2[4 + (FAST_DID_COUNT - CHUNK1_COUNT) * 4];
    req2[0] = 0x2C; req2[1] = 0x01; req2[2] = 0xF3; req2[3] = 0x00;
    for (int i = 0; i < c2_cnt; i++) {
        int idx = CHUNK1_COUNT + i;
        req2[4 + i * 4 + 0] = (uint8_t)(g_fast_dids[idx].did >> 8);
        req2[4 + i * 4 + 1] = (uint8_t)(g_fast_dids[idx].did & 0xFF);
        req2[4 + i * 4 + 2] = 0x01;
        req2[4 + i * 4 + 3] = g_fast_dids[idx].len;
    }
    rc = thor_uds_req(fd, 0x12, req2, sizeof(req2), resp, sizeof(resp), &rlen, 1000);
    if (rc == 1 && rlen >= 1 && resp[0] == 0x6C) {
        return FAST_DID_COUNT; /* All 38 DIDs packed! */
    }
    return CHUNK1_COUNT; /* Fallback: 20 core DIDs packed */
}

/* Read-only DME fault memory via UDS 0x19 0x02 0x0C (BMW F10 FS_LESEN: confirmed|pending,
 * with fallback to 0x19 0x02 0x09 if 0x0C gets NRC). NEVER sends 0x14 ClearDTC. */
typedef struct {
    uint32_t code;
    uint8_t status;
} dme_dtc_entry_t;

static int dtc_priority(uint8_t st) {
    if (st & 0x81) return 0; /* testFailed (0x01) or MIL (0x80) */
    if (st & 0x08) return 1; /* confirmedDTC */
    return 2;                /* pending / other */
}

static void apply_dme_dtcs(telemetry_t *t, const uint8_t *resp, size_t rlen, int64_t now_ms) {
    dme_dtc_entry_t list[24];
    int n = 0;

    size_t pos = 3;
    while (pos + 4 <= rlen) {
        uint32_t code = ((uint32_t)resp[pos] << 16) | ((uint32_t)resp[pos + 1] << 8) | resp[pos + 2];
        uint8_t st = resp[pos + 3];
        pos += 4;
        if (code == 0) continue;

        int found = -1;
        for (int i = 0; i < n; i++) {
            if (list[i].code == code) { found = i; break; }
        }
        if (found >= 0) {
            list[found].status |= st;
        } else if (n < 24) {
            list[n].code = code;
            list[n].status = st;
            n++;
        }
    }

    /* Stable insertion sort: active/MIL first, then confirmed, then pending */
    for (int i = 1; i < n; i++) {
        dme_dtc_entry_t key = list[i];
        int kp = dtc_priority(key.status);
        int j = i - 1;
        while (j >= 0 && dtc_priority(list[j].status) > kp) {
            list[j + 1] = list[j];
            j--;
        }
        list[j + 1] = key;
    }

    int act_cnt = 0;
    size_t ui_pos = 0, csv_pos = 0, det_pos = 0;
    t->dtc_codes[0] = '\0';
    t->dtc_csv[0] = '\0';
    t->dtc_detail[0] = '\0';

    for (int i = 0; i < n; i++) {
        uint8_t st = list[i].status;
        if (st & 0x81) act_cnt++;

        if (ui_pos + 8 < sizeof(t->dtc_codes)) {
            int w = snprintf(t->dtc_codes + ui_pos, sizeof(t->dtc_codes) - ui_pos,
                             "%s%06X", (i > 0) ? " " : "", (unsigned)list[i].code);
            if (w > 0) ui_pos += (size_t)w;
        }
        if (csv_pos + 8 < sizeof(t->dtc_csv)) {
            int w = snprintf(t->dtc_csv + csv_pos, sizeof(t->dtc_csv) - csv_pos,
                             "%s%06X", (i > 0) ? ";" : "", (unsigned)list[i].code);
            if (w > 0) csv_pos += (size_t)w;
        }
        if (det_pos + 32 < sizeof(t->dtc_detail)) {
            char flags[24] = "";
            if (st & 0x80) strcat(flags, ",MIL");
            if (st & 0x01) strcat(flags, ",ACT");
            if (st & 0x08) strcat(flags, ",CONF");
            if (st & 0x04) strcat(flags, ",PEND");
            int w = snprintf(t->dtc_detail + det_pos, sizeof(t->dtc_detail) - det_pos,
                             "%s%06X(st=0x%02X%s)", (i > 0) ? " " : "",
                             (unsigned)list[i].code, (unsigned)st, flags);
            if (w > 0) det_pos += (size_t)w;
        }
    }

    t->dtc_ok = 1;
    t->acquired_ms[AGE_DME_DTC] = now_mono_ms();
    t->dtc_cnt = n;
    t->dtc_active_cnt = act_cnt;
    t->last_dtc_ms = now_ms;
}

static int poll_dme_dtcs(int fd, int64_t now_ms) {
    static uint8_t dtc_resp[512];
    size_t rlen = 0;
    uint8_t req_0c[3] = { 0x19, 0x02, 0x0C };
    int rc = thor_uds_req(fd, 0x12, req_0c, sizeof(req_0c), dtc_resp, sizeof(dtc_resp), &rlen, 600);
    if (rc < 0) return rc;

    if (rc == 1 && rlen >= 3 && dtc_resp[0] == 0x7F) {
        /* Fallback to confirmed | testFailed mask (0x09) */
        uint8_t req_09[3] = { 0x19, 0x02, 0x09 };
        rc = thor_uds_req(fd, 0x12, req_09, sizeof(req_09), dtc_resp, sizeof(dtc_resp), &rlen, 600);
        if (rc < 0) return rc;
    }

    if (rc == 1 && rlen >= 3 && dtc_resp[0] == 0x59 && dtc_resp[1] == 0x02) {
        pthread_mutex_lock(&g_lock);
        apply_dme_dtcs(&g_tel, dtc_resp, rlen, now_ms);
        pthread_mutex_unlock(&g_lock);
        return 1;
    }
    return 0;
}

static int poll_dme_battery(int fd, int log_detail) {
    static uint8_t bat_resp[128];
    size_t rlen = 0;
    int got_soc = 0;
    int got_any = 0;
    int rc_aep = 0;
    size_t len_aep = 0;
    int aep_b0 = -1, aep_b3 = -1, aep_b4 = -1, aep_b5 = -1, aep_b20 = -1;

    uint8_t req_aep[3] = { 0x22, 0x40, 0x23 };
    int rc = thor_uds_req(fd, 0x12, req_aep, sizeof(req_aep), bat_resp, sizeof(bat_resp), &rlen, 600);
    if (rc < 0) return rc;
    rc_aep = rc;
    len_aep = rlen;
    if (rc == 1 && rlen > 0) aep_b0 = bat_resp[0];
    if (rc == 1 && rlen > 3) aep_b3 = bat_resp[3];
    if (rc == 1 && rlen > 4) aep_b4 = bat_resp[4];
    if (rc == 1 && rlen > 5) aep_b5 = bat_resp[5];
    if (rc == 1 && rlen > 20) aep_b20 = bat_resp[20];

    if (rc == 1 && rlen >= 21 && bat_resp[0] == 0x62 && bat_resp[1] == 0x40 && bat_resp[2] == 0x23) {
        int cap = (int)bat_resp[3];
        int soh = (int)bat_resp[4] - 128;
        int soc_fit = (int)bat_resp[5];
        int soc_cur = (int)bat_resp[20];
        pthread_mutex_lock(&g_lock);
        if (cap >= 30 && cap <= 250) {
            g_tel.batt_cap_ah = cap;
        }
        if (soh >= 1 && soh <= 100) {
            g_tel.batt_soh_pct = soh;
            g_tel.batt_soh_ok = 1;
            g_tel.acquired_ms[AGE_BATT_SOH] = now_mono_ms();
            got_any = 1;
        }
        if (soc_cur <= 100) {
            g_tel.batt_soc_pct = soc_cur;
            g_tel.batt_soc_ok = 1;
            g_tel.acquired_ms[AGE_BATT_SOC] = now_mono_ms();
            got_soc = 1;
            got_any = 1;
        } else if (soc_fit <= 100) {
            g_tel.batt_soc_pct = soc_fit;
            g_tel.batt_soc_ok = 1;
            g_tel.acquired_ms[AGE_BATT_SOC] = now_mono_ms();
            got_soc = 1;
            got_any = 1;
        }
        pthread_mutex_unlock(&g_lock);
    }

    if (!got_soc) {
        uint8_t req_soc[3] = { 0x22, 0x59, 0x16 };
        rc = thor_uds_req(fd, 0x12, req_soc, sizeof(req_soc), bat_resp, sizeof(bat_resp), &rlen, 600);
        if (rc < 0) return rc;
        if (rc == 1 && rlen >= 4 && bat_resp[0] == 0x62 && bat_resp[1] == 0x59 && bat_resp[2] == 0x16 && bat_resp[3] <= 200) {
            pthread_mutex_lock(&g_lock);
            g_tel.batt_soc_pct = (int)llround((double)bat_resp[3] * 0.5);
            g_tel.batt_soc_ok = 1;
            g_tel.acquired_ms[AGE_BATT_SOC] = now_mono_ms();
            pthread_mutex_unlock(&g_lock);
            got_soc = 1;
            got_any = 1;
        }
    }

    if (!got_soc) {
        uint8_t req_dfm[3] = { 0x22, 0x40, 0x01 };
        rc = thor_uds_req(fd, 0x12, req_dfm, sizeof(req_dfm), bat_resp, sizeof(bat_resp), &rlen, 600);
        if (rc < 0) return rc;
        if (rc == 1 && rlen >= 4 && bat_resp[0] == 0x62 && bat_resp[1] == 0x40 && bat_resp[2] == 0x01) {
            int pct = (int)llround((double)bat_resp[3] * 0.390625);
            if (pct < 0) pct = 0;
            if (pct > 100) pct = 100;
            pthread_mutex_lock(&g_lock);
            g_tel.batt_soc_pct = pct;
            g_tel.batt_soc_ok = 1;
            g_tel.acquired_ms[AGE_BATT_SOC] = now_mono_ms();
            pthread_mutex_unlock(&g_lock);
            got_soc = 1;
            got_any = 1;
        }
    }

    if (!got_soc) {
        uint8_t req_ilb[3] = { 0x22, 0x46, 0x0F };
        rc = thor_uds_req(fd, 0x12, req_ilb, sizeof(req_ilb), bat_resp, sizeof(bat_resp), &rlen, 600);
        if (rc < 0) return rc;
        if (rc == 1 && rlen >= 4 && bat_resp[0] == 0x62 && bat_resp[1] == 0x46 && bat_resp[2] == 0x0F) {
            int pct = (int)llround((double)bat_resp[3] * 0.390625);
            if (pct < 0) pct = 0;
            if (pct > 100) pct = 100;
            pthread_mutex_lock(&g_lock);
            g_tel.batt_soc_pct = pct;
            g_tel.batt_soc_ok = 1;
            g_tel.acquired_ms[AGE_BATT_SOC] = now_mono_ms();
            pthread_mutex_unlock(&g_lock);
            got_any = 1;
        }
    }

    if (g_verbose && log_detail) {
        int soc_ok, soc_v, soh_ok, soh_v, cap_v;
        pthread_mutex_lock(&g_lock);
        soc_ok = g_tel.batt_soc_ok; soc_v = g_tel.batt_soc_pct;
        soh_ok = g_tel.batt_soh_ok; soh_v = g_tel.batt_soh_pct;
        cap_v = g_tel.batt_cap_ah;
        pthread_mutex_unlock(&g_lock);
        fprintf(stderr, "[obd] batt aep(rc=%d len=%zu b0=0x%02X b3=%d b4=%d b5=%d b20=%d) -> soc=%d(%d) soh=%d(%d) cap=%dAh\n",
                rc_aep, len_aep, (unsigned)(aep_b0 & 0xFF), aep_b3, aep_b4, aep_b5, aep_b20,
                soc_v, soc_ok, soh_v, soh_ok, cap_v);
    }

    return got_any ? 1 : 0;
}

static void *obd_thread_fn(void *arg) {
    (void)arg;
    int64_t last_offline_log = 0;
    int consec_drops = 0;

    while (!g_stop) {
        int64_t now = now_mono_ms();
        usb_tick_and_log(now, (now - last_offline_log >= 500) ? (last_offline_log = now, 1) : 0);

        pthread_mutex_lock(&g_lock);
        snprintf(g_tel.status_msg, sizeof(g_tel.status_msg), "CONNECTING");
        pthread_mutex_unlock(&g_lock);

        int fd = tcp_connect_timeout(g_thor_host, g_thor_port, 1500);
        if (fd < 0) {
            pthread_mutex_lock(&g_lock);
            g_tel.thor_ok = 0;
            g_tel.dme_ok = 0;
            g_tel.egs_ok = 0;
            g_tel.poll_hz = 0.0;
            snprintf(g_tel.status_msg, sizeof(g_tel.status_msg), "NO_THOR");
            pthread_mutex_unlock(&g_lock);
            for (int w = 0; w < 10 && !g_stop; w++) usleep(100000);
            continue;
        }

        /* Adapter handshake (read-only) */
        uint8_t pld[64];
        size_t plen = 0;
        int atype = 0, aver = 0, can_en = 0, clamp_b = 0;
        double vbat = 0.0;

        if (thor_adapter_cmd(fd, 0xFD, 0xFD, pld, sizeof(pld), &plen, 1000) == 1 && plen >= 5 && pld[0] == 0xFD) {
            atype = ((int)pld[1] << 8) | pld[2];
            aver  = ((int)pld[3] << 8) | pld[4];
        } else {
            close(fd);
            for (int w = 0; w < 10 && !g_stop; w++) usleep(100000);
            continue;
        }
        if (thor_adapter_cmd(fd, 0xFC, 0xFC, pld, sizeof(pld), &plen, 800) == 1 && plen >= 2 && pld[0] == 0xFC) {
            vbat = pld[1] * 0.1;
        }
        if (thor_adapter_cmd(fd, 0xFA, 0xFA, pld, sizeof(pld), &plen, 800) == 1 && plen >= 3 && pld[0] == 0xFA) {
            can_en = pld[1] & 1;
            clamp_b = pld[2];
        }
        if (!can_en) {
            /* Wake CAN in RAM without RESET/EEPROM if adapter booted while car was asleep */
            thor_wake_can_ram(fd);
        }

        pthread_mutex_lock(&g_lock);
        g_tel.thor_ok = 1;
        g_tel.adapter_type = atype;
        g_tel.adapter_ver = aver;
        g_tel.adapter_vbat = vbat;
        g_tel.clamp_byte = clamp_b;
        snprintf(g_tel.status_msg, sizeof(g_tel.status_msg), "HANDSHAKE");
        pthread_mutex_unlock(&g_lock);

        /* Probe VIN on DME 0x12 and EGS 0x18 */
        uint8_t vin_req[3] = { 0x22, 0xF1, 0x90 };
        uint8_t resp[256];
        size_t rlen = 0;
        int dme_alive = 0, egs_alive = 0;

        if (thor_uds_req(fd, 0x12, vin_req, 3, resp, sizeof(resp), &rlen, 800) == 1 && rlen >= 20 && resp[0] == 0x62) {
            dme_alive = 1;
            pthread_mutex_lock(&g_lock);
            memcpy(g_tel.vin, resp + 3, 17);
            g_tel.vin[17] = '\0';
            pthread_mutex_unlock(&g_lock);
        }
        if (thor_uds_req(fd, 0x18, vin_req, 3, resp, sizeof(resp), &rlen, 800) == 1 && rlen >= 20 && resp[0] == 0x62) {
            egs_alive = 1;
            pthread_mutex_lock(&g_lock);
            if (g_tel.vin[0] == '\0') {
                memcpy(g_tel.vin, resp + 3, 17);
                g_tel.vin[17] = '\0';
            }
            pthread_mutex_unlock(&g_lock);
        }

        if (!dme_alive && !egs_alive) {
            pthread_mutex_lock(&g_lock);
            g_tel.dme_ok = 0;
            g_tel.egs_ok = 0;
            snprintf(g_tel.status_msg, sizeof(g_tel.status_msg), "NO_ECU");
            pthread_mutex_unlock(&g_lock);
            close(fd);
            for (int w = 0; w < 15 && !g_stop; w++) usleep(100000);
            continue;
        }

        int block_cnt = 0;
        size_t block_exp_bytes = 0;
        if (dme_alive) {
            block_cnt = define_dme_block(fd);
            for (int i = 0; i < block_cnt; i++) block_exp_bytes += g_fast_dids[i].len;
            poll_dme_dtcs(fd, now_mono_ms());
            poll_dme_battery(fd, 1);
        }

        /* Read EGS 8HP clutch adaptations once right at session start */
        if (egs_alive) {
            uint8_t r_cl[3] = { 0x22, 0x41, 0x3A };
            if (thor_uds_req(fd, 0x18, r_cl, 3, resp, sizeof(resp), &rlen, 600) == 1 && rlen >= 13 && resp[0] == 0x62) {
                pthread_mutex_lock(&g_lock);
                apply_egs_did(&g_tel, 0x413A, resp + 3, rlen - 3);
                pthread_mutex_unlock(&g_lock);
            }
            uint8_t r_ft[3] = { 0x22, 0x41, 0x40 };
            if (thor_uds_req(fd, 0x18, r_ft, 3, resp, sizeof(resp), &rlen, 600) == 1 && rlen >= 13 && resp[0] == 0x62) {
                pthread_mutex_lock(&g_lock);
                apply_egs_did(&g_tel, 0x4140, resp + 3, rlen - 3);
                pthread_mutex_unlock(&g_lock);
            }
            /* Initial 8HP oil temp immediately */
            uint8_t r_atf[3] = { 0x22, 0xDA, 0x12 };
            if (thor_uds_req(fd, 0x18, r_atf, 3, resp, sizeof(resp), &rlen, 600) == 1 && rlen >= 5 && resp[0] == 0x62) {
                pthread_mutex_lock(&g_lock);
                apply_egs_did(&g_tel, 0xDA12, resp + 3, rlen - 3);
                g_tel.egs_ok = 1;
                g_tel.last_egs_ms = now_mono_ms();
                pthread_mutex_unlock(&g_lock);
            }
        }

        pthread_mutex_lock(&g_lock);
        g_tel.dme_ok = dme_alive;
        g_tel.egs_ok = egs_alive;
        g_tel.block_dids = block_cnt;
        snprintf(g_tel.status_msg, sizeof(g_tel.status_msg),
                 dme_alive ? (block_cnt > 0 ? "LIVE_BLOCK" : "LIVE_SINGLE") : "EGS_ONLY");
        pthread_mutex_unlock(&g_lock);

        if (g_verbose) {
            fprintf(stderr, "[obd] connected type=0x%04X ver=0x%04X dme=%d egs=%d block=%d\n",
                    atype, aver, dme_alive, egs_alive, block_cnt);
        }

        /* Main live polling loop */
        uint32_t tick = 0;
        int64_t gear_retry_ms = 0;
        int64_t priority_retry_ms[7 + AUX_COUNT] = {0}; /* RoughRun 1..6, MAF, auxiliary */
        int single_rot = 0;
        int fail_streak = 0;
        int64_t hz_win_start = now_mono_ms();
        int hz_win_cnt = 0;
        int64_t last_clutch_ms = now_mono_ms();
        int64_t last_dtc_poll_ms = now_mono_ms();
        const char *disc_reason = "stop";
        int wheel_fails = 0;
        int64_t wheel_retry_ms = 0, wheel_dme_ms = 0;

        while (!g_stop) {
            int64_t t_now = now_mono_ms();
            int got_sample = 0;

            /* Steering wheel buttons: one read per cycle when parked, almost only them while
             * the cluster menu is open, none when moving with the menu closed or under load. */
            if (g_wheel_en && t_now >= wheel_retry_ms) {
                pthread_mutex_lock(&g_lock);
                int menu = t_now < g_wheel_menu_until;
                int wanted = wheel_wanted(&g_tel, menu, t_now);
                pthread_mutex_unlock(&g_lock);
                if (wanted) {
                    if (poll_wheel(fd, &wheel_fails, &wheel_retry_ms) < 0) { disc_reason = "wheel_sock"; break; }
                    t_now = now_mono_ms();  /* the read took ~44 ms: samples below need the real time */
                    if (menu && t_now >= wheel_retry_ms && t_now - wheel_dme_ms < WHEEL_MENU_DME_MS) {
                        usb_tick_and_log(t_now, 0);
                        continue;
                    }
                }
            }
            wheel_dme_ms = t_now;

            if (dme_alive && block_cnt > 0) {
                uint8_t req_blk[3] = { 0x22, 0xF3, 0x00 };
                int rc = thor_uds_req(fd, 0x12, req_blk, 3, resp, sizeof(resp), &rlen, 350);
                if (rc < 0) { disc_reason = "blk_sock"; break; } /* socket died or stop */
                if (rc == 1 && rlen >= 3 + block_exp_bytes && resp[0] == 0x62 && resp[1] == 0xF3 && resp[2] == 0x00) {
                    const uint8_t *p = resp + 3;
                    int64_t received = now_mono_ms();
                    pthread_mutex_lock(&g_lock);
                    for (int i = 0; i < block_cnt; i++) {
                        apply_fast_did(&g_tel, i, p, received);
                        p += g_fast_dids[i].len;
                    }
                    g_tel.boost_block_ms = received;
                    recompute_derived(&g_tel, t_now);
                    g_tel.dme_ok = 1;
                    g_tel.last_dme_ms = t_now;
                    pthread_mutex_unlock(&g_lock);
                    got_sample = 1;
                    fail_streak = 0;
                    consec_drops = 0;
                } else if (rc == 1 && rlen >= 3 && resp[0] == 0x7F && resp[2] == 0x31) {
                    /* DME dropped dynamic block (e.g., power glitch / other tool): re-define */
                    block_cnt = define_dme_block(fd);
                    block_exp_bytes = 0;
                    for (int i = 0; i < block_cnt; i++) block_exp_bytes += g_fast_dids[i].len;
                    fail_streak++;
                } else {
                    fail_streak++;
                }
            } else if (dme_alive) {
                /* Single-DID fallback if 0x2C unavailable */
                static const int fb_idx[] = { DID_RPM, DID_BOOST_PRE, DID_BOOST_TGT, DID_THROTTLE, DID_PEDAL, DID_OIL_TEMP, DID_COOLANT, DID_OIL_PRESS, DID_HPFP, DID_LAMBDA, DID_IAT, DID_BATT_IBS };
                int idx = fb_idx[single_rot % (int)(sizeof(fb_idx) / sizeof(fb_idx[0]))];
                single_rot++;
                uint8_t req1[3] = { 0x22, (uint8_t)(g_fast_dids[idx].did >> 8), (uint8_t)(g_fast_dids[idx].did & 0xFF) };
                int rc = thor_uds_req(fd, 0x12, req1, 3, resp, sizeof(resp), &rlen, 400);
                if (rc < 0) { disc_reason = "blk_sock"; break; }
                if (rc == 1 && rlen >= (size_t)(3 + g_fast_dids[idx].len) && resp[0] == 0x62) {
                    pthread_mutex_lock(&g_lock);
                    apply_fast_did(&g_tel, idx, resp + 3, now_mono_ms());
                    recompute_derived(&g_tel, t_now);
                    g_tel.dme_ok = 1;
                    g_tel.last_dme_ms = t_now;
                    pthread_mutex_unlock(&g_lock);
                    got_sample = 1;
                    fail_streak = 0;
                    consec_drops = 0;
                } else {
                    fail_streak++;
                }
            }

            /* If block only holds Chunk 1 (20 DIDs), rotate Chunk 2 DIDs every 2 ticks */
            if (dme_alive && block_cnt == CHUNK1_COUNT && (tick % 2 == 0)) {
                int idx = CHUNK1_COUNT + (int)((tick / 2) % (FAST_DID_COUNT - CHUNK1_COUNT));
                uint8_t reqc2[3] = { 0x22, (uint8_t)(g_fast_dids[idx].did >> 8), (uint8_t)(g_fast_dids[idx].did & 0xFF) };
                int rc = thor_uds_req(fd, 0x12, reqc2, 3, resp, sizeof(resp), &rlen, 350);
                if (rc < 0) { disc_reason = "c2_sock"; break; }
                if (rc == 1 && rlen >= (size_t)(3 + g_fast_dids[idx].len) && resp[0] == 0x62) {
                    pthread_mutex_lock(&g_lock);
                    apply_fast_did(&g_tel, idx, resp + 3, now_mono_ms());
                    recompute_derived(&g_tel, t_now);
                    pthread_mutex_unlock(&g_lock);
                }
            }

            uint16_t edid = scheduled_egs(tick, dme_alive, t_now >= gear_retry_ms);
            if (egs_alive && edid) {
                uint8_t re[3] = { 0x22, (uint8_t)(edid >> 8), (uint8_t)(edid & 0xFF) };
                int rc = thor_uds_req(fd, 0x18, re, 3, resp, sizeof(resp), &rlen, 400);
                if (rc < 0) { disc_reason = "egs_sock"; break; }
                if (rc == 1 && rlen >= (edid == 0xDA2A ? 7u : 5u) && resp[0] == 0x62) {
                    pthread_mutex_lock(&g_lock);
                    apply_egs_did(&g_tel, edid, resp + 3, rlen - 3);
                    g_tel.egs_ok = 1;
                    g_tel.last_egs_ms = t_now;
                    int gear_valid = g_tel.egs_gear >= 0;
                    pthread_mutex_unlock(&g_lock);
                    if (edid == 0xDA2E)
                        priority_result(&gear_retry_ms, edid, gear_valid, rc, resp, rlen, now_mono_ms());
                    if (!dme_alive) { got_sample = 1; fail_streak = 0; consec_drops = 0; usleep(150000); }
                } else {
                    if (edid == 0xDA2E) {
                        pthread_mutex_lock(&g_lock);
                        g_tel.egs_gear = -1;
                        pthread_mutex_unlock(&g_lock);
                        priority_result(&gear_retry_ms, edid, 0, rc, resp, rlen, now_mono_ms());
                    }
                    if (!dme_alive) fail_streak++;
                }
            }

            int aux = got_sample ? scheduled_aux(tick) : -1;
            uint16_t sdid = aux >= 0 ? aux_dids[aux].did : scheduled_dme(tick);
            int priority = aux >= 0 ? 7 + aux : sdid == 0x4ABC ? 6 :
                (sdid >= 0x4A30 && sdid <= 0x4A35 ? sdid - 0x4A30 : -1);
            if (dme_alive && sdid && (priority < 0 || t_now >= priority_retry_ms[priority])) {
                uint8_t rs[3] = { 0x22, (uint8_t)(sdid >> 8), (uint8_t)(sdid & 0xFF) };
                int rc = thor_uds_req(fd, 0x12, rs, 3, resp, sizeof(resp), &rlen, 350);
                if (rc < 0) { disc_reason = "slow_sock"; break; }
                int valid = rc == 1 && rlen >= (priority < 0 ? 4u : 5u) && resp[0] == 0x62;
                if (aux >= 0) {
                    size_t len = rc == 1 && rlen >= 3 && resp[0] == 0x62 ? rlen - 3 : 0;
                    pthread_mutex_lock(&g_lock);
                    valid = apply_aux(&g_tel, aux, resp + 3, len, now_mono_ms());
                    pthread_mutex_unlock(&g_lock);
                } else if (valid) {
                    pthread_mutex_lock(&g_lock);
                    apply_slow_dme_did(&g_tel, sdid, resp + 3, rlen - 3);
                    pthread_mutex_unlock(&g_lock);
                }
                if (priority >= 0)
                    priority_result(&priority_retry_ms[priority], sdid, valid, rc, resp, rlen, now_mono_ms());
            }

            /* Periodic DME DTC memory poll (every 60s, ONLY at low load so WOT/15Hz stays untouched) */
            if (dme_alive && (t_now - last_dtc_poll_ms >= 60000)) {
                double cur_rpm = 0.0, cur_ped = 0.0;
                pthread_mutex_lock(&g_lock);
                cur_rpm = g_tel.rpm;
                cur_ped = g_tel.pedal_pct;
                pthread_mutex_unlock(&g_lock);
                if (cur_rpm < 2200.0 && cur_ped < 15.0) {
                    last_dtc_poll_ms = t_now;
                    int drc = poll_dme_dtcs(fd, t_now);
                    if (drc < 0) { disc_reason = "dtc_sock"; break; }
                    if (drc == 0) drain_fd(fd, 20);
                    int brc = poll_dme_battery(fd, 0);
                    if (brc < 0) { disc_reason = "bat_sock"; break; }
                    if (brc == 0) drain_fd(fd, 20);
                }
            }

            /* Periodic EGS clutch adaptations refresh (every 60s) */
            if (egs_alive && (t_now - last_clutch_ms >= 60000)) {
                last_clutch_ms = t_now;
                uint8_t r_cl[3] = { 0x22, 0x41, 0x3A };
                if (thor_uds_req(fd, 0x18, r_cl, 3, resp, sizeof(resp), &rlen, 450) == 1 && rlen >= 13 && resp[0] == 0x62) {
                    pthread_mutex_lock(&g_lock);
                    apply_egs_did(&g_tel, 0x413A, resp + 3, rlen - 3);
                    pthread_mutex_unlock(&g_lock);
                }
                uint8_t r_ft[3] = { 0x22, 0x41, 0x40 };
                if (thor_uds_req(fd, 0x18, r_ft, 3, resp, sizeof(resp), &rlen, 450) == 1 && rlen >= 13 && resp[0] == 0x62) {
                    pthread_mutex_lock(&g_lock);
                    apply_egs_did(&g_tel, 0x4140, resp + 3, rlen - 3);
                    pthread_mutex_unlock(&g_lock);
                }
            }

            /* Update live Hz */
            if (got_sample) {
                hz_win_cnt++;
                int64_t dt = t_now - hz_win_start;
                if (dt >= 1000) {
                    double hz = (double)hz_win_cnt * 1000.0 / (double)dt;
                    pthread_mutex_lock(&g_lock);
                    g_tel.poll_hz = hz;
                    pthread_mutex_unlock(&g_lock);
                    hz_win_start = t_now;
                    hz_win_cnt = 0;
                }
                usb_tick_and_log(now_mono_ms(), 1);
            } else {
                usb_tick_and_log(now_mono_ms(), 0);
            }

            if (fail_streak >= 4) {
                /* Re-probe connection cleanly */
                disc_reason = "fail_streak";
                break;
            }
            tick++;
        }

        if (g_verbose && !g_stop) {
            fprintf(stderr, "[obd] disconnected reason=%s fail=%d\n", disc_reason, fail_streak);
        }

        /* Cleanly clear DME 0xF300 RAM slot before closing TCP 23 (even when g_stop == 1) */
        if (dme_alive && block_cnt > 0) {
            uint8_t clr[4] = { 0x2C, 0x03, 0xF3, 0x00 };
            uint8_t tx_clr[16];
            size_t txlen = build_bmwfast(tx_clr, 0x12, 0xF1, clr, sizeof(clr));
            if (send_all(fd, tx_clr, txlen) == 0) {
                drain_fd(fd, 120);
            }
        }
        close(fd);

        pthread_mutex_lock(&g_lock);
        g_tel.thor_ok = 0;
        g_tel.dme_ok = 0;
        g_tel.egs_ok = 0;
        g_tel.egs_gear = -1;
        g_tel.boost_block_ms = 0;
        for (int i = 0; i < AUX_COUNT; i++) g_tel.acquired_ms[AGE_IBS_CURRENT + i] = 0;
        g_tel.dtc_ok = 0;
        g_tel.batt_soc_ok = 0;
        g_tel.batt_soh_ok = 0;
        g_tel.poll_hz = 0.0;
        pthread_mutex_unlock(&g_lock);

        if (!g_stop) {
            int wait_ticks = (consec_drops == 0) ? 3 : 10;
            consec_drops++;
            for (int w = 0; w < wait_ticks && !g_stop; w++) usleep(100000);
        }
    }

    csv_close();
    if (csv_count || csv_dropped)
        fprintf(stderr, "[obd] csv shutdown unsaved=%u dropped=%u\n", csv_count, csv_dropped);
    return NULL;
}

/* ============================================================================
 * Lightweight Localhost HTTP Server (127.0.0.1:8765)
 * ============================================================================ */

static void url_decode_clean(const char *src, char *dst, size_t max_len) {
    size_t k = 0;
    for (size_t i = 0; src[i] && src[i] != '&' && src[i] != ' ' && k + 1 < max_len; i++) {
        char c = src[i];
        if (c == '%' && isxdigit((unsigned char)src[i + 1]) && isxdigit((unsigned char)src[i + 2])) {
            char hex[3] = { src[i + 1], src[i + 2], 0 };
            c = (char)strtol(hex, NULL, 16);
            i += 2;
        } else if (c == '+') {
            c = ' ';
        }
        if (isalnum((unsigned char)c) || c == '_' || c == '-' || c == '.' || c == '+' || c == ':' || c == ' ') {
            dst[k++] = c;
        }
    }
    dst[k] = '\0';
}

static void parse_mcu_query(const char *qs) {
    if (!qs || !*qs) return;
    char val[32];
    int mhd_changed = 0, mhd_map = 0;
    pthread_mutex_lock(&g_lock);
    const char *p = qs;
    while (*p && *p != ' ') {
        const char *eq = strchr(p, '=');
        const char *amp = strchr(p, '&');
        if (!eq || (amp && eq > amp)) break;
        size_t klen = (size_t)(eq - p);
        url_decode_clean(eq + 1, val, sizeof(val));
        if (klen == 3 && strncmp(p, "spd", 3) == 0) {
            char *end;
            double v = strtod(val, &end);
            if (end != val && !*end && isfinite(v) && v >= 0.0 && v <= 400.0) { g_tel.mcu_speed_kmh = (int)v; g_tel.acquired_ms[AGE_SPEED] = now_mono_ms(); g_tel.mcu_valid = 1; }
        } else if (klen == 4 && strncmp(p, "tach", 4) == 0) {
            char *end;
            double v = strtod(val, &end);
            g_tel.acquired_ms[AGE_CLUSTER_RPM] = 0;
            if (end != val && !*end && isfinite(v) && v >= 0 && v <= 10000) {
                g_tel.cluster_rpm = (int)v;
                g_tel.acquired_ms[AGE_CLUSTER_RPM] = now_mono_ms();
            }
        } else if (klen == 4 && strncmp(p, "gear", 4) == 0) {
            snprintf(g_tel.mcu_gear, sizeof(g_tel.mcu_gear), "%.7s", val);
            g_tel.acquired_ms[AGE_GEAR] = *val ? now_mono_ms() : 0;
            g_tel.mcu_valid = 1;
        } else if (klen == 4 && strncmp(p, "mode", 4) == 0) {
            snprintf(g_tel.mcu_mode, sizeof(g_tel.mcu_mode), "%.15s", val);
            g_tel.acquired_ms[AGE_DRIVE_MODE] = *val ? now_mono_ms() : 0;
        } else if (klen == 4 && strncmp(p, "fuel", 4) == 0) {
            char *end;
            double v = strtod(val, &end);
            if (end != val && !*end && isfinite(v) && v >= 0.0 && v <= 100.0) { g_tel.mcu_fuel_pct = (int)v; g_tel.acquired_ms[AGE_FUEL] = now_mono_ms(); }
        } else if (klen == 3 && strncmp(p, "odo", 3) == 0) {
            char *end;
            double v = strtod(val, &end);
            if (end != val && !*end && isfinite(v) && v >= 0.0 && v < 9999999.0) { g_tel.mcu_odo_km = (int)v; g_tel.acquired_ms[AGE_ODO] = now_mono_ms(); }
        } else if (klen == 3 && strncmp(p, "out", 3) == 0) {
            char *end;
            double v = strtod(val, &end);
            if (end != val && !*end && isfinite(v) && v > -60.0 && v < 90.0) { g_tel.mcu_out_temp_c = v; g_tel.acquired_ms[AGE_OUT_TEMP] = now_mono_ms(); }
        } else if (klen == 5 && strncmp(p, "oil_p", 5) == 0) {
            char *end;
            double v = strtod(val, &end);
            if (end != val && !*end && isfinite(v) && v >= 0.0 && v <= 100.0) { g_tel.mcu_oil_press_pct = (int)v; g_tel.acquired_ms[AGE_MCU_OIL_PRESS] = now_mono_ms(); }
        } else if (klen == 3 && strncmp(p, "rtc", 3) == 0) {
            if (val[0] != '\0') {
                snprintf(g_tel.mcu_rtc, sizeof(g_tel.mcu_rtc), "%.23s", val);
                g_tel.acquired_ms[AGE_RTC] = *val ? now_mono_ms() : 0;
            }
        }
        if (!amp) break;
        p = amp + 1;
    }
    {
        int64_t now = now_mono_ms();
        /* The engine speed itself must be recent: in the single-DID fallback it is read rarely. */
        int fresh = g_tel.dme_ok && g_tel.acquired_ms[DID_RPM] && now - g_tel.acquired_ms[DID_RPM] <= 400 &&
                    g_tel.acquired_ms[AGE_CLUSTER_RPM] && now - g_tel.acquired_ms[AGE_CLUSTER_RPM] <= 500;
        if (mhd_map_update(&g_mhd, g_tel.cluster_rpm, g_tel.rpm, fresh, now)) g_mhd_seen = 1;
        mhd_map = g_mhd.map;
        /* Save on change; after a failed write try again every 10 s. */
        if (mhd_map != g_mhd_saved && (!g_mhd_save_try_ms || now - g_mhd_save_try_ms >= 10000)) {
            g_mhd_save_try_ms = now;
            mhd_changed = 1;
        }
    }
    pthread_mutex_unlock(&g_lock);
    if (mhd_changed && mhd_map_save(mhd_map)) {
        pthread_mutex_lock(&g_lock);
        g_mhd_saved = mhd_map;
        g_mhd_save_try_ms = 0;
        pthread_mutex_unlock(&g_lock);
    }
}

static void reset_session_peaks(void) {
    int64_t now = now_mono_ms();
    pthread_mutex_lock(&g_lock);
    g_tel.boost_peak_bar = g_tel.dme_ok ? g_tel.boost_bar : 0.0;
    g_tel.oil_press_min_bar = (g_tel.dme_ok && g_tel.rpm >= 500.0) ? g_tel.oil_press_bar : 99.0;
    g_tel.atf_max_c = g_tel.atf_valid ? g_tel.atf_temp_c : -999.0;
    for (int i = 0; i < 6; i++) {
        g_tel.corr_hold[i] = 0.0;
        g_tel.corr_hold_ts[i] = now;
        g_tel.corr_min_sess[i] = 0.0;
    }
    pthread_mutex_unlock(&g_lock);
}

static void read_wifi_state(char *out, size_t sz) {
    out[0] = '\0';
    FILE *fp = fopen("/tmp/bmw_wifi_state", "r");
    if (!fp) return;
    if (fgets(out, (int)sz, fp)) {
        size_t n = strlen(out);
        while (n > 0 && (out[n - 1] == '\n' || out[n - 1] == '\r' || out[n - 1] == ' ')) {
            out[--n] = '\0';
        }
        /* Sanitize for JSON string safety */
        for (size_t i = 0; i < n; i++) {
            if (out[i] == '"' || out[i] == '\\' || (unsigned char)out[i] < 0x20) out[i] = '_';
        }
    }
    fclose(fp);
}

static int format_live_json(char *buf, size_t sz) {
    telemetry_t t;
    int64_t now = now_mono_ms();
    char wifi_s[64];
    read_wifi_state(wifi_s, sizeof(wifi_s));
    pthread_mutex_lock(&g_lock);
    t = g_tel;
    int mhd_map = g_mhd.map, mhd_seen = g_mhd_seen;
    pthread_mutex_unlock(&g_lock);

    int dme_age = t.last_dme_ms > 0 ? (int)(now - t.last_dme_ms) : 999999;
    int egs_age = t.last_egs_ms > 0 ? (int)(now - t.last_egs_ms) : 999999;

    return snprintf(buf, sz,
        "{\"thor_ok\":%d,\"dme_ok\":%d,\"egs_ok\":%d,\"block_dids\":%d,"
        "\"status\":\"%s\",\"wifi\":\"%s\",\"vin\":\"%s\",\"hz\":%.1f,\"dme_age_ms\":%d,\"egs_age_ms\":%d,"
        "\"vbat_ad\":%.1f,\"clamp\":%d,"
        "\"rpm\":%.1f,\"amb_hpa\":%.1f,\"boost\":%.3f,\"boost_tgt\":%.3f,\"boost_pk\":%.3f,\"map\":%.3f,"
        "\"wgdc\":%.1f,\"thr\":%.1f,\"thr_req\":%.1f,\"ped\":%.1f,"
        "\"coolant\":%.1f,\"oil_t\":%.1f,\"iat\":%.1f,"
        "\"oil_p\":%.2f,\"oil_p_tgt\":%.2f,\"oil_p_min\":%.2f,\"oil_pwm\":%.1f,"
        "\"hpfp\":%.1f,\"hpfp_tgt\":%.1f,\"lpfp\":%.2f,"
        "\"lam\":%.3f,\"lam_tgt\":%.3f,\"afr\":%.2f,\"lam_cut\":%d,\"stft\":%.3f,\"ltft\":%.3f,"
        "\"trq\":%.1f,\"load\":%.1f,\"maf\":%.1f,\"batt\":%.2f,\"wp_rpm\":%d,\"wp_t\":%.1f,"
        "\"knock_flag\":%d,\"cyl_ok\":%d,"
        "\"tim\":[%.1f,%.1f,%.1f,%.1f,%.1f,%.1f],"
        "\"corr\":[%.1f,%.1f,%.1f,%.1f,%.1f,%.1f],"
        "\"corr_min\":[%.1f,%.1f,%.1f,%.1f,%.1f,%.1f],"
        "\"misf\":[%d,%d,%d,%d,%d,%d],\"misf_tot\":%d,"
        "\"rough\":[%.2f,%.2f,%.2f,%.2f,%.2f,%.2f],"
        "\"spark\":[%.2f,%.2f,%.2f,%.2f,%.2f,%.2f],"
        "\"kref\":[%.2f,%.2f,%.2f,%.2f,%.2f,%.2f],"
        "\"atf_ok\":%d,\"atf_t\":%.1f,\"atf_max\":%.1f,\"tcc\":%d,\"egs_gear\":%d,\"egs_in\":%d,\"egs_out\":%d,"
        "\"cl_ok\":%d,\"cl_p\":[%d,%d,%d,%d,%d],\"cl_t\":[%d,%d,%d,%d,%d],"
        "\"usb_ok\":%d,\"usb_pct\":%.1f,\"usb_free_gb\":%.2f,\"usb_tot_gb\":%.2f,"
        "\"csv_pending\":%u,\"csv_dropped\":%u,"
        "\"usb_rot\":%d,\"csv_ok\":%d,\"csv_full\":%d,\"csv_rows\":%u,\"csv_sec\":%d,\"csv_name\":\"%s\","
        "\"dtc_ok\":%d,\"dtc_cnt\":%d,\"dtc_act\":%d,\"dtc_codes\":\"%s\","
        "\"batt_soc_ok\":%d,\"batt_soc\":%d,\"batt_soh_ok\":%d,\"batt_soh\":%d,\"batt_cap_ah\":%d,\"mhd_map\":%d,\"mhd_map_seen\":%d}",
        t.thor_ok, t.dme_ok, t.egs_ok, t.block_dids,
        t.status_msg, wifi_s, t.vin, safe_f(t.poll_hz, 0), dme_age, egs_age,
        safe_f(t.adapter_vbat, 0), t.clamp_byte,
        safe_f(t.rpm, 0), safe_f(t.ambient_hpa, 0),
        safe_f(t.boost_bar, 0), safe_f(t.boost_tgt_bar, 0), safe_f(t.boost_peak_bar, 0), safe_f(t.map_bar, 0),
        safe_f(t.wgdc_pct, 0), safe_f(t.throttle_pct, 0), safe_f(t.throttle_req_pct, 0), safe_f(t.pedal_pct, 0),
        safe_f(t.coolant_c, 0), safe_f(t.oil_temp_c, 0), safe_f(t.iat_c, 0),
        safe_f(t.oil_press_bar, 0), safe_f(t.oil_press_tgt_bar, 0),
        (t.oil_press_min_bar < 50.0 ? t.oil_press_min_bar : 0.0), safe_f(t.oil_pwm_pct, 0),
        safe_f(t.hpfp_bar, 0), safe_f(t.hpfp_tgt_bar, 0), safe_f(t.lpfp_bar, 0),
        safe_f(t.lambda_act, 0), safe_f(t.lambda_tgt, 0), safe_f(t.afr_act, 0), t.lambda_cut,
        safe_f(t.stft, 0), safe_f(t.ltft, 0),
        safe_f(t.torque_nm, 0), safe_f(t.rel_load_pct, 0), safe_f(t.maf_kgh, 0),
        safe_f(t.batt_v, 0), t.wpump_rpm, safe_f(t.wpump_temp_c, 0),
        t.knock_flag, t.cyl_timing_valid,
        safe_f(t.timing_c[0], 0), safe_f(t.timing_c[1], 0), safe_f(t.timing_c[2], 0),
        safe_f(t.timing_c[3], 0), safe_f(t.timing_c[4], 0), safe_f(t.timing_c[5], 0),
        safe_f(t.corr_hold[0], 0), safe_f(t.corr_hold[1], 0), safe_f(t.corr_hold[2], 0),
        safe_f(t.corr_hold[3], 0), safe_f(t.corr_hold[4], 0), safe_f(t.corr_hold[5], 0),
        safe_f(t.corr_min_sess[0], 0), safe_f(t.corr_min_sess[1], 0), safe_f(t.corr_min_sess[2], 0),
        safe_f(t.corr_min_sess[3], 0), safe_f(t.corr_min_sess[4], 0), safe_f(t.corr_min_sess[5], 0),
        t.misf_c[0], t.misf_c[1], t.misf_c[2], t.misf_c[3], t.misf_c[4], t.misf_c[5], t.misf_tot,
        safe_f(t.rough_c[0], 0), safe_f(t.rough_c[1], 0), safe_f(t.rough_c[2], 0),
        safe_f(t.rough_c[3], 0), safe_f(t.rough_c[4], 0), safe_f(t.rough_c[5], 0),
        safe_f(t.spark_c[0], 0), safe_f(t.spark_c[1], 0), safe_f(t.spark_c[2], 0),
        safe_f(t.spark_c[3], 0), safe_f(t.spark_c[4], 0), safe_f(t.spark_c[5], 0),
        safe_f(t.kref_c[0], 0), safe_f(t.kref_c[1], 0), safe_f(t.kref_c[2], 0),
        safe_f(t.kref_c[3], 0), safe_f(t.kref_c[4], 0), safe_f(t.kref_c[5], 0),
        t.atf_valid, safe_f(t.atf_temp_c, 0), (t.atf_max_c > -900.0 ? t.atf_max_c : 0.0),
        t.tcc_state, t.egs_gear, t.egs_in_rpm, t.egs_out_rpm,
        t.clutch_valid, t.clutch_p[0], t.clutch_p[1], t.clutch_p[2], t.clutch_p[3], t.clutch_p[4],
        t.clutch_t[0], t.clutch_t[1], t.clutch_t[2], t.clutch_t[3], t.clutch_t[4],
        t.usb_mounted, safe_f(t.usb_pct, 0), safe_f(t.usb_free_gb, 0), safe_f(t.usb_total_gb, 0),
        t.csv_pending, t.csv_dropped, t.usb_rotated_cnt, t.csv_active, t.csv_full_stop, t.csv_rows, t.csv_elapsed_sec, t.csv_name,
        t.dtc_ok, t.dtc_cnt, t.dtc_active_cnt, t.dtc_codes,
        t.batt_soc_ok, t.batt_soc_pct, t.batt_soh_ok, t.batt_soh_pct, t.batt_cap_ah, mhd_map, mhd_seen);
}

static void handle_http_client(int cfd) {
    struct timeval tv = { 0, 500000 };
    setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    static char req[1024];
    ssize_t n = recv(cfd, req, sizeof(req) - 1, 0);
    if (n <= 0) return;
    req[n] = '\0';

    static char body[4096];
    int blen = 0;

    if (strncmp(req, "GET /live.json", 14) == 0) {
        if (req[14] == '?') {
            char *end = strchr(req + 15, ' ');
            if (end) *end = '\0';
            parse_mcu_query(req + 15);
        }
        blen = format_live_json(body, sizeof(body));
    } else if (strncmp(req, "GET /reset", 10) == 0) {
        reset_session_peaks();
        blen = snprintf(body, sizeof(body), "{\"reset\":true}");
    } else if (strncmp(req, "GET /wheel?after=", 17) == 0) {
        char *end = NULL;
        errno = 0;
        long after = strtol(req + 17, &end, 10);
        if (end == req + 17 || errno) after = -1;
        int64_t now = now_mono_ms();
        pthread_mutex_lock(&g_lock);
        g_wheel_menu_until = strncmp(end, "&menu=1", 7) == 0 ? now + WHEEL_MENU_HOLD_MS : 0;
        blen = wheel_json(&g_wheel, g_wheel_en, now, after, body, sizeof(body));
        pthread_mutex_unlock(&g_lock);
    } else if (strncmp(req, "GET /health", 11) == 0) {
        blen = snprintf(body, sizeof(body), "{\"ok\":true}");
    } else {
        const char *nf = "HTTP/1.0 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        send_all(cfd, (const uint8_t *)nf, strlen(nf));
        return;
    }

    if (blen < 0) blen = 0;
    if ((size_t)blen >= sizeof(body)) blen = (int)sizeof(body) - 1;

    char hdr[320];
    int hlen = snprintf(hdr, sizeof(hdr),
                        "HTTP/1.1 200 OK\r\n"
                        "Content-Type: application/json\r\n"
                        "Access-Control-Allow-Origin: *\r\n"
                        "Cache-Control: no-store\r\n"
                        "Content-Length: %d\r\n"
                        "Connection: close\r\n\r\n", blen);
    send_all(cfd, (const uint8_t *)hdr, (size_t)hlen);
    send_all(cfd, (const uint8_t *)body, (size_t)blen);
}

static void run_http_server(void) {
    int lfd = socket(AF_INET, SOCK_STREAM, 0);
    if (lfd < 0) {
        perror("socket");
        return;
    }
    int one = 1;
    setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));

    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_port = htons((uint16_t)g_http_port);
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    if (bind(lfd, (struct sockaddr *)&sa, sizeof(sa)) < 0) {
        perror("bind");
        close(lfd);
        return;
    }
    if (listen(lfd, 8) < 0) {
        perror("listen");
        close(lfd);
        return;
    }

    while (!g_stop) {
        fd_set rfds;
        FD_ZERO(&rfds);
        FD_SET(lfd, &rfds);
        struct timeval tv = { 0, 250000 };
        int sr = select(lfd + 1, &rfds, NULL, NULL, &tv);
        if (sr <= 0) continue;
        int cfd = accept(lfd, NULL, NULL);
        if (cfd >= 0) {
            handle_http_client(cfd);
            close(cfd);
        }
    }
    close(lfd);
}

/* ============================================================================
 * Entry Point
 * ============================================================================ */

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--host") == 0 && i + 1 < argc) {
            snprintf(g_thor_host, sizeof(g_thor_host), "%s", argv[++i]);
        } else if (strcmp(argv[i], "--port") == 0 && i + 1 < argc) {
            g_thor_port = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--http-port") == 0 && i + 1 < argc) {
            g_http_port = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--usb-dir") == 0 && i + 1 < argc) {
            snprintf(g_usb_override, sizeof(g_usb_override), "%s", argv[++i]);
        } else if (strcmp(argv[i], "--map-state") == 0 && i + 1 < argc) {
            snprintf(g_mhd_state_path, sizeof(g_mhd_state_path), "%s", argv[++i]);
        } else if (strcmp(argv[i], "--usb-rotate-high") == 0 && i + 1 < argc) {
            double v = strtod(argv[++i], NULL);
            if (isfinite(v) && v >= 0.0 && v <= 100.0) g_rot_high_pct = v;
        } else if (strcmp(argv[i], "--usb-rotate-low") == 0 && i + 1 < argc) {
            double v = strtod(argv[++i], NULL);
            if (isfinite(v) && v >= 0.0 && v <= 100.0) g_rot_low_pct = v;
        } else if (strcmp(argv[i], "--sim-rtc-1970") == 0) {
            g_sim_rtc_1970 = 1;
        } else if (strcmp(argv[i], "--wheel") == 0) {
            g_wheel_en = 1;
        } else if (strcmp(argv[i], "--wheel-voice") == 0) {
            g_wheel_en = g_wheel_voice = 1;
        } else if (strcmp(argv[i], "-v") == 0) {
            g_verbose = 1;
        }
    }

    setvbuf(stderr, NULL, _IONBF, 0);
    mhd_map_load();
    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, handle_signal);
    signal(SIGINT, handle_signal);

    fprintf(stderr, "[obd] daemon starting host=%s:%d http=127.0.0.1:%d\n",
            g_thor_host, g_thor_port, g_http_port);

    memset(&g_tel, 0, sizeof(g_tel));
    g_tel.egs_gear = -1;
    g_tel.oil_press_min_bar = 99.0;
    g_tel.atf_max_c = -999.0;
    snprintf(g_tel.status_msg, sizeof(g_tel.status_msg), "STARTING");

    pthread_t obd_thr;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 512 * 1024);
    int rc_thr = pthread_create(&obd_thr, &attr, obd_thread_fn, NULL);
    pthread_attr_destroy(&attr);
    if (rc_thr != 0) {
        perror("pthread_create");
        return 1;
    }

    run_http_server();

    g_stop = 1;
    pthread_join(obd_thr, NULL);
    return 0;
}
