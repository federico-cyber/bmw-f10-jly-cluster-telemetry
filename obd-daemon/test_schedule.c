/* SPDX-License-Identifier: GPL-3.0-or-later */
#define main daemon_main
#include "bmw_obd_daemon.c"
#undef main
#include <assert.h>

static void test_cadence(void) {
    unsigned auxiliary[AUX_COUNT] = {0};
    unsigned maf = 0, rough[6] = {0}, health[SLOW_DME_COUNT] = {0};
    unsigned atf = 0, gear = 0, tcc = 0, shafts = 0;
    for (unsigned tick = 0; tick < 960; tick++) {
        uint16_t e = scheduled_egs(tick, 1, 1);
        uint16_t d = scheduled_dme(tick);
        int aux = scheduled_aux(tick);
        if (aux >= 0) {
            assert((tick % 2) && !d && !e && aux < AUX_COUNT);
            auxiliary[aux]++;
        }
        assert(!(e && d));  /* single extra query, even with chunk-2 fallback */
        assert((tick % 2) || !(e || d));
        if (d == 0x4ABC) maf++;
        else if (d >= 0x4A30 && d <= 0x4A35) rough[d - 0x4A30]++;
        else if (d) {
            unsigned i = 0;
            while (i < SLOW_DME_COUNT && d != g_slow_dme_dids[i]) i++;
            assert(i < SLOW_DME_COUNT);
            health[i]++;
        }
        switch (e) {
        case 0xDA12: atf++; break;
        case 0xDA22: tcc++; break;
        case 0xDA2A: shafts++; break;
        case 0xDA2E: gear++; break;
        case 0: break;
        default: assert(0);
        }
        assert(scheduled_egs(tick, 1, 0) == (e == 0xDA2E ? 0 : e));
        assert(scheduled_egs(tick, 0, 0) != 0 && scheduled_egs(tick, 0, 0) != 0xDA2E);
        assert(scheduled_egs(tick, 0, 1) != 0);
    }
    for (unsigned i = 0; i < AUX_COUNT; i++) assert(auxiliary[i] == 12);
    assert(maf == 48 && gear == 48 && atf == 48 && tcc == 24 && shafts == 24);
    for (int i = 0; i < 6; i++) assert(rough[i] == 16);
    assert(SLOW_DME_COUNT == 16);
    for (unsigned i = 0; i < SLOW_DME_COUNT; i++) assert(health[i] == 3);
}

static void test_auxiliary(void) {
    telemetry_t t = {.dme_ok = 1};
    uint8_t bytes[] = {0x25, 0x1C};  /* 9500, -10 A */
    uint8_t bad[] = {255,255};
    for (int i = 0; i < AUX_COUNT; i++) {
        assert(apply_aux(&t, i, bytes, aux_dids[i].bytes, 10));
        assert(auxiliary_valid(&t, i, 30010));
        assert(auxiliary_valid(&t, i, 9));  /* stamped while waiting for the lock */
        assert(!auxiliary_valid(&t, i, 30011));
        assert(!apply_aux(&t, i, bad, aux_dids[i].bytes, 30012));
        assert(!auxiliary_valid(&t, i, 30012));
        assert(!apply_aux(&t, i, bytes, 0, 30012));
        assert(!apply_aux(&t, i, bytes, 3, 30012));
    }
    assert(t.auxiliary[AGE_IBS_CURRENT - AGE_IBS_CURRENT] == -10.0);
    uint8_t zero[] = {0,0};
    assert(apply_aux(&t, AGE_WPUMP_CURRENT - AGE_IBS_CURRENT, zero, 1, 200));
    assert(t.auxiliary[AGE_WPUMP_CURRENT - AGE_IBS_CURRENT] == 0);
    apply_fast_did(&t, DID_BOOST_PRE, bytes, 100);
    apply_fast_did(&t, DID_BOOST_TGT, bytes, 100);
    assert(!boost_pair_valid(&t, 100));
    t.boost_block_ms = 100;
    assert(boost_pair_valid(&t, 350));
    assert(boost_pair_valid(&t, 99));
    assert(!boost_pair_valid(&t, 351));
    apply_fast_did(&t, DID_BOOST_PRE, bytes, 150);
    assert(!boost_pair_valid(&t, 150));
    t.dme_ok = 0;
    assert(!auxiliary_valid(&t, AGE_WPUMP_CURRENT - AGE_IBS_CURRENT, 201));
}

static void test_gear(void) {
    int pair[2];
    assert(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
    uint8_t frame[32], resp[32], req[] = {0x22, 0xDA, 0x2E};
    uint8_t stale[] = {0x62, 0xDA, 0x22, 0, 2};
    uint8_t valid[] = {0x62, 0xDA, 0x2E, 0, 5};
    size_t n = build_bmwfast(frame, 0xF1, 0x18, stale, sizeof(stale));
    assert(send_all(pair[1], frame, n) == 0);
    n = build_bmwfast(frame, 0xF1, 0x18, valid, sizeof(valid));
    assert(send_all(pair[1], frame, n) == 0);
    size_t len = 0;
    assert(thor_uds_req(pair[0], 0x18, req, sizeof(req), resp, sizeof(resp), &len, 100) == 1);
    assert(len == sizeof(valid) && memcmp(resp, valid, len) == 0);
    telemetry_t t = { .egs_gear = -1 };
    apply_egs_did(&t, 0xDA2E, resp + 3, len - 3);
    assert(t.egs_gear == 5);
    resp[4] = 0xff;
    apply_egs_did(&t, 0xDA2E, resp + 3, len - 3);
    assert(t.egs_gear == -1);
    close(pair[0]);
    close(pair[1]);
}

static void wheel_feed(wheel_t *w, int voice, int roll, int64_t now) {
    uint8_t p[WHEEL_LEN] = {0};
    p[6] = (uint8_t)voice;
    p[8] = (uint8_t)roll;
    wheel_update(w, p, 1, now);
}

/* Parked: always read. Moving or speed unknown: only with the menu open. Under load: never. */
static void test_wheel_wanted(void) {
    telemetry_t t;
    memset(&t, 0, sizeof(t));
    assert(!wheel_wanted(&t, 0, 10000) && wheel_wanted(&t, 1, 10000));
    t.acquired_ms[AGE_SPEED] = 9000;
    assert(wheel_wanted(&t, 0, 10000));
    assert(!wheel_wanted(&t, 0, 9000 + WHEEL_SPEED_MAX_AGE_MS + 1));
    t.mcu_speed_kmh = 5;
    assert(!wheel_wanted(&t, 0, 10000) && wheel_wanted(&t, 1, 10000));
    t.mcu_speed_kmh = 0;
    t.dme_ok = 1;
    t.rpm = 800;
    assert(wheel_wanted(&t, 0, 10000));
    t.rpm = 3600;
    assert(!wheel_wanted(&t, 0, 10000) && !wheel_wanted(&t, 1, 10000));
    t.rpm = 800;
    t.pedal_pct = 60;
    assert(!wheel_wanted(&t, 0, 10000) && !wheel_wanted(&t, 1, 10000));
}

static void test_wheel(void) {
    char out[128];
    wheel_t w = {0};
    wheel_feed(&w, 1, 1, 100);            /* held when reading starts: no event */
    wheel_feed(&w, 1, 0, 900);
    wheel_feed(&w, 0, 0, 940);
    assert(w.seq == 0);
    wheel_t held = {0};                   /* thumbwheel held when reading starts, then after a gap */
    wheel_feed(&held, 0, 1, 100);
    wheel_feed(&held, 0, 1, 144);
    wheel_feed(&held, 0, 0, 188);
    wheel_feed(&held, 0, 1, 5000);
    wheel_feed(&held, 0, 1, 5044);
    assert(held.seq == 0);
    wheel_feed(&w, 0, 3, 1000);           /* one click up seen by two reads */
    wheel_feed(&w, 0, 3, 1044);
    wheel_feed(&w, 0, 0, 1088);
    wheel_feed(&w, 0, 2, 1132);
    wheel_feed(&w, 0, 0, 1176);
    wheel_feed(&w, 0, 1, 1220);           /* pressed */
    wheel_feed(&w, 0, 1, 1264);
    assert(w.seq == 2);                   /* the event comes at the release */
    wheel_feed(&w, 0, 0, 1308);
    wheel_feed(&w, 1, 0, 1400);           /* voice, short */
    wheel_feed(&w, 0, 0, 1550);
    for (int64_t t = 2000; t <= 3000; t += 50) wheel_feed(&w, 1, 0, t); /* voice, long */
    wheel_feed(&w, 0, 0, 3050);
    wheel_json(&w, 1, 3060, 0, out, sizeof(out));
    assert(!strcmp(out, "{\"on\":1,\"ok\":1,\"seq\":5,\"ev\":\"udevV\"}"));
    wheel_json(&w, 1, 3060, 3, out, sizeof(out));
    assert(strstr(out, "\"ev\":\"vV\""));
    wheel_json(&w, 1, 3060, -1, out, sizeof(out));
    assert(strstr(out, "\"seq\":5,\"ev\":\"\""));
    wheel_json(&w, 1, 3060, 4294967297L, out, sizeof(out)); /* never truncated to 1 */
    assert(strstr(out, "\"ev\":\"\""));
    wheel_json(&w, 1, 9999, 99, out, sizeof(out)); /* number from an older daemon, stale read */
    assert(strstr(out, "\"ok\":0,\"seq\":5,\"ev\":\"\""));
    wheel_feed(&w, 0, 3, 20000);          /* after a gap the first read only sets the state */
    wheel_feed(&w, 0, 0, 20040);
    assert(w.seq == 5);
    wheel_t press = {0};                  /* thumbwheel held: one long event, none at the release */
    wheel_feed(&press, 0, 0, 100);
    for (int64_t t = 200; t <= 2000; t += 50) wheel_feed(&press, 0, 1, t);
    wheel_feed(&press, 0, 0, 2050);
    assert(press.seq == 1 && press.ev[1] == 'E');
    wheel_t quiet = {0};                  /* voice button not enabled: ignored */
    uint8_t p[WHEEL_LEN] = {0};
    wheel_update(&quiet, p, 0, 100);
    p[6] = 1;
    wheel_update(&quiet, p, 0, 150);
    p[6] = 0;
    wheel_update(&quiet, p, 0, 300);
    assert(quiet.seq == 0);
    for (int i = 0; i < 100; i++) {       /* ring: the newest 32 events survive */
        wheel_feed(&w, 0, i % 2 ? 2 : 3, 20100 + i * 80);
        wheel_feed(&w, 0, 0, 20140 + i * 80);
    }
    wheel_json(&w, 1, 28060, 0, out, sizeof(out));
    assert(w.seq == 105 && strstr(out, "\"ev\":\"udududududududududududududududud\""));
}

int main(void) {
    int64_t retry[2] = {0};
    priority_result(&retry[0], 0x4ABC, 0, 0, NULL, 42, 500);
    assert(retry[0] == 10500 && !retry[1]);
    priority_result(&retry[0], 0x4ABC, 1, 1, NULL, 0, 10501);
    assert(!retry[0]);
    test_cadence();
    test_gear();
    test_auxiliary();
    test_wheel();
    test_wheel_wanted();
    puts("PASS: steering wheel buttons, telemetry cadence, EGS-only/backoff, stale replies and gear");
    return 0;
}
