/* SPDX-License-Identifier: GPL-3.0-or-later
 * Exercise the real CSV writer with a temporary mount and a controlled clock.
 */
#define _GNU_SOURCE
#include <unistd.h>
#include <stdio.h>
static int fail_sync, fail_flush;
static int probe_fsync(int fd);
static int probe_fflush(FILE *fp);
#define fsync probe_fsync
#define fflush probe_fflush
#define main daemon_main
#include "bmw_obd_daemon.c"
#undef main
#include <assert.h>
#undef fsync
#undef fflush

static int probe_fsync(int fd) {
    if (fail_sync) {
        fail_sync = 0;
        errno = EIO;
        return -1;
    }
    return fsync(fd);
}

static int probe_fflush(FILE *fp) {
    if (fail_flush) {
        fail_flush = 0;
        int full = open("/dev/full", O_WRONLY);
        assert(full >= 0);
        assert(dup2(full, fileno(fp)) >= 0);
        close(full);
    }
    return fflush(fp);
}

static void test_age(void) {
    telemetry_t t = { .egs_gear = -1 };
    uint8_t bytes[] = {0, 40};
    apply_fast_did(&t, DID_RPM, bytes, 500);
    apply_fast_did(&t, DID_RPM, bytes, 800);
    apply_slow_dme_did(&t, 0x4ABC, bytes, 1);
    assert(!t.acquired_ms[AGE_MAF]);
    apply_slow_dme_did(&t, 0x4A32, bytes, 2);
    assert(t.acquired_ms[AGE_ROUGH_C3] && !t.acquired_ms[AGE_ROUGH_C2]);
    t.acquired_ms[AGE_DME_DTC] = 500;
    t.acquired_ms[AGE_BATT_SOC] = 500;
    t.acquired_ms[AGE_BATT_SOH] = 500;
    t.acquired_ms[AGE_SPEED] = 1001;
    t.acquired_ms[AGE_CLUSTER_RPM] = 100;
    csv_enqueue(1000, &t);
    char *field = strtok(csv_ring[0].line, ",");
    for (int i = 0; i < 98; i++) field = strtok(NULL, ",");
    assert(field && atoi(field) == 200);
    for (int i = 1; i < AGE_COUNT; i++) {
        field = strtok(NULL, ",");
        assert(field && age_names[i]);
        if (i == AGE_SPEED) assert(atoi(field) == 0);
        if (i == AGE_MAF || i == AGE_BATT_SOC || i == AGE_BATT_SOH || i == AGE_DME_DTC) assert(atoi(field) == -1);
        if (i == AGE_CLUSTER_RPM) assert(atoi(field) == 900);
    }
    /* All five v5.3 fields are empty while disconnected. */
    assert(!strcmp(field + strlen(field) + 1, ",,,,\n"));
    assert(!strtok(NULL, ",\n"));
    csv_count = 0;
}

int main(void) {
    test_age();
    strcpy(g_usb_override, "usb");
    strcpy(g_tel.mcu_rtc, "20261212_074312");
    g_sim_rtc_1970 = 1;
    assert(mkdir("usb", 0700) == 0);
    g_tel.mcu_speed_kmh = 21;
    usb_tick_and_log(3000, 1);
    assert(g_tel.csv_active);
    csv_close();
    assert(rename("usb", "away") == 0);
    for (int i = 0; i < 50; i++) {
        g_tel.mcu_speed_kmh = 22 + i;
        usb_tick_and_log(5100 + i * 60, 1);
    }
    assert(!g_tel.csv_active && g_tel.csv_pending == 50);
    /* Confirm that replay preserves the capture time, not the recovery time. */
    long long first_timestamp = atoll(csv_ring[csv_head].line);
    usleep(20000);
    long long reconnect = now_epoch_ms();
    assert(first_timestamp < reconnect);
    assert(rename("away", "usb") == 0);
    g_tel.mcu_speed_kmh = 72;
    usb_tick_and_log(8200, 1);
    assert(g_tel.csv_rows == 51);
    assert(g_tel.csv_pending == 0 && g_tel.csv_dropped == 0);
    FILE *fp = fopen(g_csv_fullpath, "r");
    assert(fp);
    static char line[4096];
    assert(fgets(line, sizeof(line), fp) && !strncmp(line, "ts_ms,", 6));
    for (int speed = 22; speed <= 72; speed++) {
        assert(fgets(line, sizeof(line), fp));
        int actual = -1;
        long long timestamp = 0;
        assert(sscanf(line, "%lld,%*[^,],%*d,%*d,%*f,%d", &timestamp, &actual) == 2);
        assert(actual == speed);
        if (speed == 22) assert(timestamp == first_timestamp);
        if (speed < 72) assert(timestamp < reconnect);
    }
    assert(!fgets(line, sizeof(line), fp));
    fclose(fp);

    /* Fail a flush after the stdio buffer has accepted a row. */
    fail_flush = 1;
    usb_tick_and_log(9300, 1);
    assert(!g_tel.csv_active && g_tel.csv_pending == 1);
    usb_tick_and_log(10300, 1);
    assert(g_tel.csv_active && g_tel.csv_rows == 2 && g_tel.csv_pending == 0);
    csv_close();

    assert(rename("usb", "away") == 0);
    usb_tick_and_log(10500, 1);
    usb_tick_and_log(100500, 1);
    assert(g_tel.csv_pending == 2 && !g_tel.csv_dropped);
    usb_tick_and_log(100501, 1);
    assert(g_tel.csv_pending == 2 && g_tel.csv_dropped == 1);
    for (unsigned i = 0; i < CSV_CAPACITY; i++)
        usb_tick_and_log(100502 + i, 1);
    assert(g_tel.csv_pending == CSV_CAPACITY && g_tel.csv_dropped == 3);
    assert(rename("away", "usb") == 0);
    usb_tick_and_log(105000, 1);
    assert(g_tel.csv_rows == CSV_CAPACITY && g_tel.csv_dropped == 4 && !g_tel.csv_pending);
    csv_close();
    /* Replace the volume without an intervening "absent" scan. Even a
     * namesake CSV on the new disk must not fool the open-stream check. */
    g_tel.mcu_speed_kmh = 73;
    usb_tick_and_log(110000, 1);
    assert(g_tel.csv_pending == 1);
    assert(rename("usb", "oldstick") == 0);
    assert(mkdir("usb", 0700) == 0 && mkdir("usb/bmw-logs", 0700) == 0);
    int placeholder = open(g_csv_fullpath, O_WRONLY | O_CREAT | O_EXCL, 0600);
    assert(placeholder >= 0);
    close(placeholder);
    g_tel.mcu_speed_kmh = 74;
    usb_tick_and_log(110100, 1);
    assert(g_tel.csv_rows == 2 && !g_tel.csv_pending);
    struct stat stream, current;
    assert(fstat(fileno(g_csv_fp), &stream) == 0 && stat(g_csv_fullpath, &current) == 0);
    assert(stream.st_dev == current.st_dev && stream.st_ino == current.st_ino);

    /* Changed mount path with the old file still available and writable. */
    strcpy(g_usb_override, "usb2");
    assert(mkdir("usb2", 0700) == 0);
    usb_tick_and_log(112500, 1);
    assert(!strncmp(g_csv_fullpath, "usb2/", 5));
    assert(g_tel.csv_rows == 1);
    g_tel.mcu_speed_kmh = 75;
    usb_tick_and_log(112600, 1);
    g_tel.mcu_speed_kmh = 76;
    fail_sync = 1;
    usb_tick_and_log(117600, 1);
    assert(!fail_sync && !g_tel.csv_active && g_tel.csv_pending == 3);
    static char expected[3][sizeof(csv_ring[0].line)];
    for (unsigned i = 0; i < 3; i++)
        strcpy(expected[i], csv_ring[(csv_head + i) % CSV_CAPACITY].line);
    usleep(20000);
    g_tel.mcu_speed_kmh = 77;
    usb_tick_and_log(118700, 1);
    assert(g_tel.csv_rows == 4 && !g_tel.csv_pending);
    fp = fopen(g_csv_fullpath, "r");
    assert(fp && fgets(line, sizeof(line), fp));
    for (int i = 0; i < 3; i++)
        assert(fgets(line, sizeof(line), fp) && !strcmp(line, expected[i]));
    fclose(fp);
    csv_close();
    assert(rename("usb2", "lost") == 0);
    usb_tick_and_log(122000, 1);
    assert(g_tel.csv_pending == 1);
    assert(rename("lost", "usb2") == 0);
    usb_tick_and_log(125000, 0);
    assert(!g_tel.csv_pending && g_tel.csv_rows == 1);
    csv_close();
    puts("MOUNT IDENTITY AND FAILED FSYNC REPLAY PASSED");
    puts("CSV USB RECOVERY, I/O FAILURE, TIME AND CAPACITY LIMITS PASSED");
    return 0;
}
