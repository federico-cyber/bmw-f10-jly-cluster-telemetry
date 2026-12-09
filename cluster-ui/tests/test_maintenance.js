#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const vm = require("vm");
const path = require("path");

const jsPath = path.join(
    __dirname,
    "../etc/logging/MaintenanceState.js"
);
let src = fs.readFileSync(jsPath, "utf8");
// Strip Qt QML .pragma library directive so Node vm can evaluate it cleanly
src = src.replace(/^\s*\.pragma\s+library\s*\r?\n/, "");

function loadModule() {
    const sandbox = {
        Math: Math,
        Date: Date,
        JSON: JSON,
        Number: Number,
        String: String,
        isNaN: isNaN,
        isFinite: isFinite,
        parseInt: parseInt,
        parseFloat: parseFloat,
        console: console,
    };
    vm.createContext(sandbox);
    vm.runInContext(src, sandbox, { filename: "MaintenanceState.js" });
    return sandbox;
}

function makeMockFuncs(initialMap) {
    const store = Object.assign({}, initialMap || {});
    return {
        store,
        restore_properity(key, defVal) {
            return Object.prototype.hasOwnProperty.call(store, key) ? store[key] : defVal;
        },
        setProperty(key, val) {
            store[key] = String(val);
        },
    };
}

// 1. Clean open-source defaults -> 14 items, ALL unset (-1 / ""), ZERO alerts on fresh install
{
    const m = loadModule();
    const funcs = makeMockFuncs();
    m.init(funcs);
    const items = m.getItems();
    assert.strictEqual(items.length, 14, "Catalog should have 14 items");

    for (const it of items) {
        assert.strictEqual(it.lastKm, -1, `${it.id} default lastKm must be -1`);
        assert.strictEqual(it.lastDate, "", `${it.id} default lastDate must be empty`);
        assert.strictEqual(it.enabled, true, `${it.id} should be enabled by default`);
    }

    const ev = m.evaluateAll(150000, true, { rtcDate: "2026-12-05" });
    assert.strictEqual(ev.hasAlert, false, "Clean defaults must not alert on fresh install");
    assert.strictEqual(ev.dueCount, 0);
    assert.strictEqual(ev.soonCount, 0);
    assert.strictEqual(ev.badgeText, "");
    assert.strictEqual(ev.footerText, "");

    const unsetIds = ev.items.filter(x => x.status === m.ST_UNSET).map(x => x.id);
    assert.strictEqual(unsetIds.length, 14, "All 14 items must start as ST_UNSET");
}

// 2. parseYmd edge cases (single-digit day/month, slashes, 1970, leap year)
{
    const m = loadModule();
    assert.strictEqual(m.parseYmd("2026-12-02", 2024).str, "2026-12-02");
    assert.strictEqual(m.parseYmd("2026-12-2", 2024).str, "2026-12-02");
    assert.strictEqual(m.parseYmd("2026/7/13", 2024).str, "2026-07-13");
    assert.strictEqual(m.parseYmd("20260713", 2024).str, "2026-07-13");
    assert.strictEqual(m.parseYmd("1970-00-00", 2024), null);
    assert.strictEqual(m.parseYmd("1970-01-01", 2024), null);
    assert.strictEqual(m.parseYmd("2024-02-29", 2020).str, "2024-02-29");
    assert.strictEqual(m.parseYmd("2025-02-29", 2020), null);

    // getTodayYmd falls back cleanly when rtcDate is 1970
    const tBad = m.getTodayYmd({ rtcDate: "1970-00-00", dateTime: ["1970-00-00"] });
    // Note: in host test environment Date() is 2026, so getTodayYmd falls back to sysDate >= 2024
    assert.strictEqual(tBad.valid, true);
    const tGood = m.getTodayYmd({ rtcDate: "2026-12-2" });
    assert.strictEqual(tGood.valid, true);
    assert.strictEqual(tGood.str, "2026-12-02");
}

// 3. addMonths (Jan 31 + 1m clamping, leap year, 60m) & diffDays
{
    const m = loadModule();
    const jan31 = m.parseYmd("2026-01-31", 2020);
    assert.strictEqual(m.addMonths(jan31, 1).str, "2026-02-28");
    const jan31_2024 = m.parseYmd("2024-01-31", 2020);
    assert.strictEqual(m.addMonths(jan31_2024, 1).str, "2024-02-29");
    const jul13 = m.parseYmd("2026-07-13", 2020);
    assert.strictEqual(m.addMonths(jul13, 60).str, "2031-07-13");
    assert.strictEqual(m.diffDays(m.parseYmd("2026-12-01", 2020), m.parseYmd("2026-12-31", 2020)), 30);
    assert.strictEqual(m.diffDays(m.parseYmd("2026-12-10", 2020), m.parseYmd("2026-12-01", 2020)), -9);
}

// 4. Km-only, date-only, combined worst-wins, sorting & banner limit
{
    const m = loadModule();
    const funcs = makeMockFuncs();
    m.init(funcs);

    // Oil: lastKm 233000 + 10000 = 243000 (500 km remaining -> SOON amber)
    m.updateItem("oil", { lastKm: 233000, lastDate: "2026-05-01" }, funcs);
    // Spark: lastKm 212000 + 30000 = 242000 (-500 km overdue -> DUE red)
    m.updateItem("spark", { lastKm: 212000, intervalKm: 30000, lastDate: "2024-01-01" }, funcs);
    // Inspection: date only, interval 24m, lastDate 2024-12-20 -> due 2026-12-20 (18 days left -> SOON amber)
    m.updateItem("inspection", { lastDate: "2024-12-20" }, funcs);
    // Brake fluid: date only, OK (lastDate 2026-01-01 -> due 2028-01-01)
    m.updateItem("brake_fluid", { lastDate: "2026-01-01" }, funcs);
    // Disabled item even if overdue must not alert
    m.updateItem("custom1", { enabled: false, lastKm: 100000, intervalKm: 5000 }, funcs);

    const ev = m.evaluateAll(242500, true, { rtcDate: "2026-12-02" });
    assert.strictEqual(ev.hasAlert, true);
    assert.strictEqual(ev.isRed, true);
    assert.strictEqual(ev.dueCount, 1);
    assert.strictEqual(ev.soonCount, 2);
    assert.strictEqual(ev.urgentList.length, 3);
    assert.strictEqual(ev.urgentList[0].id, "spark", "Overdue RED item must sort first");
    assert.strictEqual(ev.urgentList[0].urgentShort, "-500 km");
    assert.ok(ev.badgeText.indexOf("3 SCADENZE") === 0);
}

// 5. Missing clock (simulated 1970) -> no false date alert, km still works
{
    const m = loadModule();
    const funcs = makeMockFuncs();
    m.init(funcs);
    // Override Date to simulate 1970 clock on cluster
    const RealDate = Date;
    m.Date = class FakeDate extends RealDate {
        constructor(...args) {
            if (args.length === 0) return new RealDate("1970-01-01T12:00:00Z");
            return new RealDate(...args);
        }
    };
    m.Date.UTC = RealDate.UTC;

    m.updateItem("inspection", { lastDate: "2024-01-01" }, funcs);
    m.updateItem("oil", { lastKm: 230000, lastDate: "2024-01-01" }, funcs);

    const ev = m.evaluateAll(240500, true, { rtcDate: "1970-00-00", dateTime: ["1970-00-00"] });
    assert.strictEqual(ev.dateValid, false);
    assert.strictEqual(ev.missingClock, true);
    // Only oil should trigger (via km), NOT inspection (date-only without valid clock)
    assert.strictEqual(ev.dueCount, 1);
    assert.strictEqual(ev.urgentList.length, 1);
    assert.strictEqual(ev.urgentList[0].id, "oil");
}

// 6. markDoneNow, resetItem, serialize/init round-trip, corrupt JSON recovery, USB importJson
{
    const m = loadModule();
    const funcs = makeMockFuncs();
    m.init(funcs);

    m.updateItem("oil", { lastKm: 230000, lastDate: "2025-01-01" }, funcs);
    let ev = m.evaluateAll(242000, true, { rtcDate: "2026-12-02" });
    assert.strictEqual(ev.dueCount, 1);

    m.markDoneNow("oil", 150500, true, { rtcDate: "2026-12-02" }, funcs);
    ev = m.evaluateAll(150500, true, { rtcDate: "2026-12-02" });
    assert.strictEqual(ev.hasAlert, false);
    const oilItem = m.getItemById("oil");
    assert.strictEqual(oilItem.lastKm, 150500);
    assert.strictEqual(oilItem.lastDate, "2026-12-02");

    // Persistence round-trip
    const m2 = loadModule();
    m2.init(funcs);
    const oil2 = m2.getItemById("oil");
    assert.strictEqual(oil2.lastKm, 150500);
    assert.strictEqual(oil2.lastDate, "2026-12-02");

    // USB partial import + sanitization (no single quotes, preserves oil!)
    const imp = m2.importJson(JSON.stringify({
        v: 1,
        items: [
            { id: "atf", lastKm: 185000, lastDate: "2026-06-01" },
            { id: "custom1", enabled: true, name: "Olio 'Ripartitore' xDrive", intervalKm: 50000, lastKm: 185000 }
        ]
    }), funcs);
    assert.strictEqual(imp.ok, true);
    assert.strictEqual(imp.count, 2);
    assert.strictEqual(m2.getItemById("oil").lastKm, 150500, "Partial import must preserve untouched items");
    assert.strictEqual(m2.getItemById("atf").lastKm, 185000);
    assert.strictEqual(m2.getItemById("atf").lastDate, "2026-06-01");
    assert.ok(m2.getItemById("custom1").name.indexOf("'") === -1, "Single quotes must be sanitized");

    // Reset item
    m2.resetItem("oil", funcs);
    assert.strictEqual(m2.getItemById("oil").lastKm, -1);
    assert.strictEqual(m2.getItemById("oil").lastDate, "");

    // Corrupt JSON recovery
    const m3 = loadModule();
    m3.init(makeMockFuncs({ maintV3: "{corrupt_json" }));
    assert.strictEqual(m3.getItems().length, 14);
}

// 7. Stock JLY MCU oil sync (one-time live import from slot 0)
{
    const m = loadModule();
    const funcs = makeMockFuncs();
    m.init(funcs);
    assert.strictEqual(m.isOilSyncedFromMcu(), false);

    // Uninitialized 0xFFFFFF must be ignored
    const gUninit = { mainTentMileage: [0xFFFFFF], mainTentReminder: [0xFFFFFF], mainTentState: [0] };
    assert.strictEqual(m.syncOilFromStockMcu(gUninit, 150000, true, funcs), false);
    assert.strictEqual(m.isOilSyncedFromMcu(), false);

    // Remaining mode (st=0): interval=10000, rem=5200 at odo=150000 -> dueKm=155200 -> lastKm=145200
    const gRem = { mainTentMileage: [10000], mainTentReminder: [5200], mainTentState: [0] };
    assert.strictEqual(m.syncOilFromStockMcu(gRem, 150000, true, funcs), true);
    assert.strictEqual(m.isOilSyncedFromMcu(), true);
    assert.strictEqual(m.getItemById("oil").lastKm, 145200);
    assert.strictEqual(m.getItemById("oil").intervalKm, 10000);

    // Subsequent calls must NOT overwrite once synced, and flag must persist across init()
    const gOther = { mainTentMileage: [15000], mainTentReminder: [1000], mainTentState: [0] };
    assert.strictEqual(m.syncOilFromStockMcu(gOther, 150000, true, funcs), false);
    const mReload = loadModule();
    mReload.init(funcs);
    assert.strictEqual(mReload.isOilSyncedFromMcu(), true);
    assert.strictEqual(mReload.getItemById("oil").lastKm, 145200);

    // Overdue mode (st=2): interval=10000, rem=1200 at odo=150000 -> dueKm=148800 -> lastKm=138800
    const m2 = loadModule();
    const funcs2 = makeMockFuncs();
    m2.init(funcs2);
    const gDue = { mainTentMileage: [10000], mainTentReminder: [1200], mainTentState: [2] };
    assert.strictEqual(m2.syncOilFromStockMcu(gDue, 150000, true, funcs2), true);
    assert.strictEqual(m2.getItemById("oil").lastKm, 138800);

    // Manual edit to oil locks out MCU overwrite
    const m3 = loadModule();
    const funcs3 = makeMockFuncs();
    m3.init(funcs3);
    m3.updateItem("oil", { lastKm: 146000 }, funcs3);
    assert.strictEqual(m3.isOilSyncedFromMcu(), true);
    assert.strictEqual(m3.syncOilFromStockMcu(gRem, 150000, true, funcs3), false);
    assert.strictEqual(m3.getItemById("oil").lastKm, 146000);
}

console.log("ALL MAINTENANCE STATE TESTS PASSED!");
