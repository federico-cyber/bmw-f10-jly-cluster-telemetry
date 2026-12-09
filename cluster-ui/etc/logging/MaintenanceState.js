.pragma library

// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
// Multi-item maintenance tracker for JLY BMW F10 Cluster (LOGGING v5.0)
// Strict ES5 only (Qt 5.14 QML JS engine compatible: no let/const, no arrow functions, no template literals).

var ST_OFF = 0;
var ST_UNSET = 1;
var ST_OK = 2;
var ST_SOON = 3;
var ST_DUE = 4;

var STORAGE_KEY = "maintV3";

var _items = [];
var _listeners = [];
var _revision = 0;
var _controller = null;
var _oilSyncedFromMcu = false;

function defaultItems() {
    return [
        { id: "oil",         name: "Olio motore e filtro", shortName: "OLIO MOT.",   enabled: true, lastKm: -1, lastDate: "", intervalKm: 10000, intervalMonths: 12, warnKm: 1000, warnDays: 30 },
        { id: "spark",       name: "Candele",              shortName: "CANDELE",     enabled: true, lastKm: -1, lastDate: "", intervalKm: 20000, intervalMonths: 36, warnKm: 1500, warnDays: 30 },
        { id: "atf",         name: "Olio cambio ZF 8HP",   shortName: "OLIO 8HP",    enabled: true, lastKm: -1, lastDate: "", intervalKm: 60000, intervalMonths: 60, warnKm: 2000, warnDays: 30 },
        { id: "diff",        name: "Olio differenziale",   shortName: "OLIO DIFF.",  enabled: true, lastKm: -1, lastDate: "", intervalKm: 60000, intervalMonths: 60, warnKm: 2000, warnDays: 30 },
        { id: "air",         name: "Filtro aria",          shortName: "FILT. ARIA",  enabled: true, lastKm: -1, lastDate: "", intervalKm: 20000, intervalMonths: 24, warnKm: 1000, warnDays: 30 },
        { id: "cabin",       name: "Filtro abitacolo",     shortName: "FILT. ABIT.", enabled: true, lastKm: -1, lastDate: "", intervalKm: 20000, intervalMonths: 12, warnKm: 1000, warnDays: 30 },
        { id: "brake_fluid", name: "Liquido freni",        shortName: "LIQ. FRENI",  enabled: true, lastKm: -1, lastDate: "", intervalKm: 0,     intervalMonths: 24, warnKm: 1000, warnDays: 30 },
        { id: "pads_f",      name: "Pastiglie anteriori",  shortName: "PAST. ANT.",  enabled: true, lastKm: -1, lastDate: "", intervalKm: 40000, intervalMonths: 0,  warnKm: 2000, warnDays: 30 },
        { id: "pads_r",      name: "Pastiglie posteriori", shortName: "PAST. POST.", enabled: true, lastKm: -1, lastDate: "", intervalKm: 40000, intervalMonths: 0,  warnKm: 2000, warnDays: 30 },
        { id: "coolant",     name: "Liquido refrigerante", shortName: "REFRIG.",     enabled: true, lastKm: -1, lastDate: "", intervalKm: 80000, intervalMonths: 48, warnKm: 2000, warnDays: 30 },
        { id: "belt",        name: "Cinghia servizi",      shortName: "CINGHIA",     enabled: true, lastKm: -1, lastDate: "", intervalKm: 80000, intervalMonths: 60, warnKm: 2000, warnDays: 30 },
        { id: "inspection",  name: "Revisione auto",       shortName: "REVISIONE",   enabled: true, lastKm: -1, lastDate: "", intervalKm: 0,     intervalMonths: 24, warnKm: 1000, warnDays: 30 },
        { id: "custom1",     name: "Bobine accensione",    shortName: "BOBINE",      enabled: true, lastKm: -1, lastDate: "", intervalKm: 80000, intervalMonths: 60, warnKm: 2000, warnDays: 30 },
        { id: "custom2",     name: "Batteria AGM",         shortName: "BATTERIA",    enabled: true, lastKm: -1, lastDate: "", intervalKm: 0,     intervalMonths: 60, warnKm: 1000, warnDays: 30 }
    ];
}

function pad2(n) {
    var v = Math.floor(Number(n) || 0);
    return (v < 10 && v >= 0) ? ("0" + v) : String(v);
}

function daysInMonth(y, m) {
    var yi = Math.floor(Number(y) || 2024);
    var mi = Math.floor(Number(m) || 1);
    if (mi === 2) {
        var leap = ((yi % 4 === 0) && (yi % 100 !== 0)) || (yi % 400 === 0);
        return leap ? 29 : 28;
    }
    if (mi === 4 || mi === 6 || mi === 9 || mi === 11) return 30;
    return 31;
}

function formatKm(n) {
    var num = Math.round(Number(n) || 0);
    var neg = num < 0;
    var s = String(Math.abs(num));
    var out = "";
    var cnt = 0;
    for (var i = s.length - 1; i >= 0; i--) {
        out = s.charAt(i) + out;
        cnt++;
        if (cnt === 3 && i > 0) {
            out = "." + out;
            cnt = 0;
        }
    }
    return neg ? ("-" + out) : out;
}

function parseYmd(str, minYear) {
    if (str === undefined || str === null) return null;
    var s = String(str).replace(/^\s+|\s+$/g, "");
    if (s.length === 0) return null;
    var minY = (minYear !== undefined && minYear !== null) ? Number(minYear) : 2020;

    var y = 0, m = 0, d = 0;
    if (/^\d{8}$/.test(s)) {
        y = parseInt(s.substring(0, 4), 10);
        m = parseInt(s.substring(4, 6), 10);
        d = parseInt(s.substring(6, 8), 10);
    } else {
        var parts = s.split(/[-/]/);
        if (parts.length !== 3) return null;
        if (!/^\d+$/.test(parts[0]) || !/^\d+$/.test(parts[1]) || !/^\d+$/.test(parts[2])) return null;
        y = parseInt(parts[0], 10);
        m = parseInt(parts[1], 10);
        d = parseInt(parts[2], 10);
    }
    if (!isFinite(y) || !isFinite(m) || !isFinite(d)) return null;
    if (y < minY || y > 2099) return null;
    if (m < 1 || m > 12) return null;
    var maxD = daysInMonth(y, m);
    if (d < 1 || d > maxD) return null;
    return {
        y: y,
        m: m,
        d: d,
        str: String(y) + "-" + pad2(m) + "-" + pad2(d)
    };
}

function formatDateIt(ymdStr) {
    var p = parseYmd(ymdStr, 2000);
    if (!p) return "--/--/----";
    return pad2(p.d) + "/" + pad2(p.m) + "/" + String(p.y);
}

function formatMonthYearIt(ymdStr) {
    var p = parseYmd(ymdStr, 2000);
    if (!p) return "--/----";
    return pad2(p.m) + "/" + String(p.y);
}

function getTodayYmd(g) {
    if (g && g.rtcDate !== undefined && g.rtcDate !== null) {
        var p1 = parseYmd(g.rtcDate, 2024);
        if (p1) {
            return { valid: true, y: p1.y, m: p1.m, d: p1.d, str: p1.str };
        }
    }
    if (g && g.dateTime && g.dateTime.length >= 1) {
        var p2 = parseYmd(g.dateTime[0], 2024);
        if (p2) {
            return { valid: true, y: p2.y, m: p2.m, d: p2.d, str: p2.str };
        }
    }
    var now = new Date();
    var sy = now.getFullYear();
    if (sy >= 2024 && sy <= 2099) {
        var sm = now.getMonth() + 1;
        var sd = now.getDate();
        return { valid: true, y: sy, m: sm, d: sd, str: String(sy) + "-" + pad2(sm) + "-" + pad2(sd) };
    }
    return { valid: false, y: 0, m: 0, d: 0, str: "" };
}

function addMonths(ymd, months) {
    if (!ymd) return null;
    var addM = Math.floor(Number(months) || 0);
    var totalMonths = (ymd.y * 12 + (ymd.m - 1)) + addM;
    var ny = Math.floor(totalMonths / 12);
    var nm = (totalMonths % 12) + 1;
    var maxD = daysInMonth(ny, nm);
    var nd = ymd.d > maxD ? maxD : ymd.d;
    return {
        y: ny,
        m: nm,
        d: nd,
        str: String(ny) + "-" + pad2(nm) + "-" + pad2(nd)
    };
}

function diffDays(fromYmd, toYmd) {
    if (!fromYmd || !toYmd) return 0;
    var t1 = Date.UTC(fromYmd.y, fromYmd.m - 1, fromYmd.d);
    var t2 = Date.UTC(toYmd.y, toYmd.m - 1, toYmd.d);
    return Math.round((t2 - t1) / 86400000);
}

function sanitizeAsciiText(val, fallback, maxLen) {
    if (val === undefined || val === null) return fallback;
    var s = String(val);
    // Replace single quotes and control/non-ASCII chars so JSON passed to shell is always safe
    s = s.replace(/['"\x60\\]/g, " ");
    var out = "";
    for (var i = 0; i < s.length; i++) {
        var code = s.charCodeAt(i);
        if (code >= 32 && code <= 126) {
            out += s.charAt(i);
        } else if (code >= 192 && code <= 255) {
            // Map common accented Italian vowels cleanly to ASCII
            var ch = s.charAt(i);
            if ("àáâãä".indexOf(ch) >= 0 || "ÀÁÂÃÄ".indexOf(ch) >= 0) out += "a";
            else if ("èéêë".indexOf(ch) >= 0 || "ÈÉÊË".indexOf(ch) >= 0) out += "e";
            else if ("ìíîï".indexOf(ch) >= 0 || "ÌÍÎÏ".indexOf(ch) >= 0) out += "i";
            else if ("òóôõö".indexOf(ch) >= 0 || "ÒÓÔÕÖ".indexOf(ch) >= 0) out += "o";
            else if ("ùúûü".indexOf(ch) >= 0 || "ÙÚÛÜ".indexOf(ch) >= 0) out += "u";
            else out += " ";
        }
    }
    out = out.replace(/\s+/g, " ").replace(/^\s+|\s+$/g, "");
    if (out.length === 0) return fallback;
    if (maxLen && out.length > maxLen) out = out.substring(0, maxLen);
    return out;
}

function sanitizeInt(val, defVal, minVal, maxVal) {
    var n = Number(val);
    if (!isFinite(n)) return defVal;
    n = Math.round(n);
    if (n < minVal) n = minVal;
    if (n > maxVal) n = maxVal;
    return n;
}

function cloneItem(it) {
    return {
        id: it.id,
        name: it.name,
        shortName: it.shortName,
        enabled: !!it.enabled,
        lastKm: it.lastKm,
        lastDate: it.lastDate,
        intervalKm: it.intervalKm,
        intervalMonths: it.intervalMonths,
        warnKm: it.warnKm,
        warnDays: it.warnDays
    };
}

function ensureInitialized() {
    if (_items.length === 0) {
        _items = defaultItems();
    }
}

function setController(ctrl) {
    _controller = ctrl;
}

function getController() {
    return _controller;
}

function addListener(cb) {
    if (typeof cb !== "function") return;
    for (var i = 0; i < _listeners.length; i++) {
        if (_listeners[i] === cb) return;
    }
    _listeners.push(cb);
}

function removeListener(cb) {
    var out = [];
    for (var i = 0; i < _listeners.length; i++) {
        if (_listeners[i] !== cb) out.push(_listeners[i]);
    }
    _listeners = out;
}

function notifyListeners() {
    for (var i = 0; i < _listeners.length; i++) {
        try {
            _listeners[i](_revision);
        } catch (e) {}
    }
}

function mergeParsedList(rawList, allowCustomNames) {
    var defs = defaultItems();
    var byId = {};
    for (var i = 0; i < rawList.length; i++) {
        var r = rawList[i];
        if (r && typeof r === "object" && r.id) {
            byId[String(r.id)] = r;
        }
    }
    var merged = [];
    var matchedCount = 0;
    for (var j = 0; j < defs.length; j++) {
        var d = defs[j];
        var src = byId[d.id];
        if (!src) {
            merged.push(d);
            continue;
        }
        matchedCount++;
        var item = cloneItem(d);
        if (src.enabled !== undefined) {
            item.enabled = !!src.enabled;
        }
        if (src.lastKm !== undefined && src.lastKm !== null) {
            var lk = Number(src.lastKm);
            item.lastKm = (isFinite(lk) && lk >= 0 && lk <= 2000000) ? Math.round(lk) : -1;
        }
        if (src.lastDate !== undefined && src.lastDate !== null) {
            var pDate = parseYmd(src.lastDate, 2020);
            item.lastDate = pDate ? pDate.str : "";
        }
        if (src.intervalKm !== undefined) {
            item.intervalKm = sanitizeInt(src.intervalKm, d.intervalKm, 0, 500000);
        }
        if (src.intervalMonths !== undefined) {
            item.intervalMonths = sanitizeInt(src.intervalMonths, d.intervalMonths, 0, 240);
        }
        if (src.warnKm !== undefined) {
            item.warnKm = sanitizeInt(src.warnKm, d.warnKm, 100, 20000);
        }
        if (src.warnDays !== undefined) {
            item.warnDays = sanitizeInt(src.warnDays, d.warnDays, 1, 180);
        }
        if (allowCustomNames && (d.id === "custom1" || d.id === "custom2")) {
            if (src.name !== undefined) {
                item.name = sanitizeAsciiText(src.name, d.name, 26);
            }
            if (src.shortName !== undefined) {
                item.shortName = sanitizeAsciiText(src.shortName, d.shortName, 12);
            } else if (src.name !== undefined) {
                item.shortName = sanitizeAsciiText(item.name.toUpperCase(), d.shortName, 12);
            }
        }
        merged.push(item);
    }
    return { items: merged, matchedCount: matchedCount };
}

function serialize() {
    ensureInitialized();
    var compact = [];
    for (var i = 0; i < _items.length; i++) {
        var it = _items[i];
        var row = {
            id: it.id,
            enabled: it.enabled ? true : false,
            lastKm: it.lastKm,
            lastDate: it.lastDate,
            intervalKm: it.intervalKm,
            intervalMonths: it.intervalMonths,
            warnKm: it.warnKm,
            warnDays: it.warnDays
        };
        if (it.id === "custom1" || it.id === "custom2") {
            row.name = it.name;
            row.shortName = it.shortName;
        }
        compact.push(row);
    }
    return JSON.stringify({ v: 1, oilSyncedFromMcu: _oilSyncedFromMcu ? true : false, items: compact });
}

function init(funcs) {
    var defs = defaultItems();
    _items = defs;
    _oilSyncedFromMcu = false;
    if (!funcs || typeof funcs.restore_properity !== "function") {
        _revision++;
        return;
    }
    try {
        var raw = funcs.restore_properity(STORAGE_KEY, "");
        if (raw && String(raw).length > 2) {
            var parsed = JSON.parse(String(raw));
            var arr = null;
            if (parsed && parsed.items && parsed.items.length !== undefined) {
                arr = parsed.items;
                if (parsed.oilSyncedFromMcu === true) {
                    _oilSyncedFromMcu = true;
                }
            } else if (parsed && parsed.length !== undefined) {
                arr = parsed;
            }
            if (arr) {
                var res = mergeParsedList(arr, true);
                _items = res.items;
            }
        }
    } catch (e) {
        _items = defs;
        _oilSyncedFromMcu = false;
    }
    _revision++;
}

function save(funcs) {
    ensureInitialized();
    if (funcs && typeof funcs.setProperty === "function") {
        try {
            funcs.setProperty(STORAGE_KEY, serialize());
        } catch (e) {}
    }
    _revision++;
    notifyListeners();
}

function importJson(jsonStr, funcs) {
    ensureInitialized();
    if (!jsonStr || String(jsonStr).replace(/^\s+|\s+$/g, "").length === 0) {
        return { ok: false, count: 0, error: "File JSON vuoto" };
    }
    var parsed = null;
    try {
        parsed = JSON.parse(String(jsonStr));
    } catch (e) {
        return { ok: false, count: 0, error: "JSON non valido" };
    }
    var arr = null;
    if (parsed && parsed.items && parsed.items.length !== undefined) {
        arr = parsed.items;
    } else if (parsed && parsed.length !== undefined) {
        arr = parsed;
    }
    if (!arr || arr.length === 0) {
        return { ok: false, count: 0, error: "Nessuna voce trovata" };
    }

    // Merge onto CURRENT items so partial USB imports preserve untouched items
    var currentById = {};
    for (var i = 0; i < _items.length; i++) {
        currentById[_items[i].id] = cloneItem(_items[i]);
    }
    var matchedCount = 0;
    for (var k = 0; k < arr.length; k++) {
        var src = arr[k];
        if (!src || typeof src !== "object" || !src.id) continue;
        var key = String(src.id);
        if (!currentById[key]) continue;
        matchedCount++;
        var cur = currentById[key];
        if (src.enabled !== undefined) cur.enabled = !!src.enabled;
        if (src.lastKm !== undefined && src.lastKm !== null) {
            var lk = Number(src.lastKm);
            cur.lastKm = (isFinite(lk) && lk >= 0 && lk <= 2000000) ? Math.round(lk) : -1;
        }
        if (src.lastDate !== undefined && src.lastDate !== null) {
            var pd = parseYmd(src.lastDate, 2020);
            cur.lastDate = pd ? pd.str : "";
        }
        if (src.intervalKm !== undefined) {
            cur.intervalKm = sanitizeInt(src.intervalKm, cur.intervalKm, 0, 500000);
        }
        if (src.intervalMonths !== undefined) {
            cur.intervalMonths = sanitizeInt(src.intervalMonths, cur.intervalMonths, 0, 240);
        }
        if (src.warnKm !== undefined) {
            cur.warnKm = sanitizeInt(src.warnKm, cur.warnKm, 100, 20000);
        }
        if (src.warnDays !== undefined) {
            cur.warnDays = sanitizeInt(src.warnDays, cur.warnDays, 1, 180);
        }
        if (key === "custom1" || key === "custom2") {
            if (src.name !== undefined) {
                cur.name = sanitizeAsciiText(src.name, cur.name, 26);
            }
            if (src.shortName !== undefined) {
                cur.shortName = sanitizeAsciiText(src.shortName, cur.shortName, 12);
            } else if (src.name !== undefined) {
                cur.shortName = sanitizeAsciiText(cur.name.toUpperCase(), cur.shortName, 12);
            }
        }
    }
    if (matchedCount === 0) {
        return { ok: false, count: 0, error: "ID voci non riconosciuti" };
    }
    var nextList = [];
    for (var j = 0; j < _items.length; j++) {
        nextList.push(currentById[_items[j].id]);
    }
    _items = nextList;
    if (matchedCount > 0) {
        for (var m = 0; m < arr.length; m++) {
            if (arr[m] && String(arr[m].id) === "oil") {
                _oilSyncedFromMcu = true;
                break;
            }
        }
    }
    save(funcs);
    return { ok: true, count: matchedCount, error: "" };
}

function getItems() {
    ensureInitialized();
    var out = [];
    for (var i = 0; i < _items.length; i++) {
        out.push(cloneItem(_items[i]));
    }
    return out;
}

function getItemById(id) {
    ensureInitialized();
    for (var i = 0; i < _items.length; i++) {
        if (_items[i].id === id) return cloneItem(_items[i]);
    }
    return null;
}

function updateItem(id, patch, funcs) {
    ensureInitialized();
    if (!patch || typeof patch !== "object") return false;
    for (var i = 0; i < _items.length; i++) {
        if (_items[i].id !== id) continue;
        var it = _items[i];
        if (patch.enabled !== undefined) it.enabled = !!patch.enabled;
        if (patch.lastKm !== undefined) {
            var lk = Number(patch.lastKm);
            it.lastKm = (isFinite(lk) && lk >= 0 && lk <= 2000000) ? Math.round(lk) : -1;
        }
        if (patch.lastDate !== undefined) {
            var pd = parseYmd(patch.lastDate, 2020);
            it.lastDate = pd ? pd.str : "";
        }
        if (patch.intervalKm !== undefined) {
            it.intervalKm = sanitizeInt(patch.intervalKm, it.intervalKm, 0, 500000);
        }
        if (patch.intervalMonths !== undefined) {
            it.intervalMonths = sanitizeInt(patch.intervalMonths, it.intervalMonths, 0, 240);
        }
        if (patch.warnKm !== undefined) {
            it.warnKm = sanitizeInt(patch.warnKm, it.warnKm, 100, 20000);
        }
        if (patch.warnDays !== undefined) {
            it.warnDays = sanitizeInt(patch.warnDays, it.warnDays, 1, 180);
        }
        if ((it.id === "custom1" || it.id === "custom2") && patch.name !== undefined) {
            it.name = sanitizeAsciiText(patch.name, it.name, 26);
            if (patch.shortName === undefined) {
                it.shortName = sanitizeAsciiText(it.name.toUpperCase(), it.shortName, 12);
            }
        }
        if ((it.id === "custom1" || it.id === "custom2") && patch.shortName !== undefined) {
            it.shortName = sanitizeAsciiText(patch.shortName, it.shortName, 12);
        }
        if (id === "oil") {
            _oilSyncedFromMcu = true;
        }
        save(funcs);
        return true;
    }
    return false;
}

function isOilSyncedFromMcu() {
    return !!_oilSyncedFromMcu;
}

function syncOilFromStockMcu(g, curOdo, odoValid, funcs) {
    ensureInitialized();
    if (_oilSyncedFromMcu || !odoValid) return false;
    var odoNum = Math.round(Number(curOdo) || 0);
    if (!isFinite(odoNum) || odoNum < 10000) return false;
    if (!g || !g.mainTentMileage || !g.mainTentReminder || !g.mainTentState) return false;

    var interval = Number(g.mainTentMileage[0]);
    var rem = Number(g.mainTentReminder[0]);
    var st = Number(g.mainTentState[0]);
    if (!isFinite(interval) || interval === 0xFFFFFF || interval < 2000 || interval > 50000) return false;
    if (!isFinite(rem) || rem === 0xFFFFFF || rem < 0 || rem > 100000) return false;

    var dueKm = (st === 2) ? (odoNum - rem) : (odoNum + rem);
    var mcuLastKm = Math.round(dueKm - interval);
    if (!isFinite(mcuLastKm) || mcuLastKm < 100000 || mcuLastKm > odoNum + 1000) return false;

    for (var i = 0; i < _items.length; i++) {
        if (_items[i].id === "oil") {
            _items[i].lastKm = mcuLastKm;
            _items[i].intervalKm = Math.round(interval);
            _oilSyncedFromMcu = true;
            save(funcs);
            return true;
        }
    }
    return false;
}

function markDoneNow(id, curOdo, odoValid, g, funcs) {
    ensureInitialized();
    var today = getTodayYmd(g);
    var patch = { enabled: true };
    if (odoValid && isFinite(Number(curOdo)) && Number(curOdo) >= 0) {
        patch.lastKm = Math.round(Number(curOdo));
    }
    if (today.valid) {
        patch.lastDate = today.str;
    }
    return updateItem(id, patch, funcs);
}

function resetItem(id, funcs) {
    return updateItem(id, { lastKm: -1, lastDate: "" }, funcs);
}

function formatDaysShort(days) {
    var d = Math.round(Number(days) || 0);
    if (d <= 0) {
        var late = Math.abs(d);
        if (late === 0) return "oggi";
        if (late >= 60) return "scad. " + Math.round(late / 30) + " mesi";
        return "scad. " + late + " gg";
    }
    if (d >= 60) {
        return "tra " + Math.round(d / 30) + " mesi";
    }
    return "tra " + d + " gg";
}

function evaluateItem(item, curOdo, odoValid, todayYmd) {
    var odoNum = Math.round(Number(curOdo) || 0);
    var lastYmd = parseYmd(item.lastDate, 2020);
    var hasToday = todayYmd && todayYmd.valid === true;

    var res = {
        id: item.id,
        name: item.name,
        shortName: item.shortName,
        enabled: !!item.enabled,
        lastKm: item.lastKm,
        lastDate: lastYmd ? lastYmd.str : "",
        intervalKm: item.intervalKm,
        intervalMonths: item.intervalMonths,
        warnKm: item.warnKm,
        warnDays: item.warnDays,

        status: ST_OFF,
        kmActive: false,
        dueKm: -1,
        remKm: 0,
        kmStatus: ST_UNSET,

        dateActive: false,
        dueDate: "",
        remDays: 0,
        dateStatus: ST_UNSET,
        dateMissingClock: false,

        urgentShort: "",
        detailLine: "",
        nextDueLine: "",
        statusLabel: "OFF",
        urgencyScore: 9999999
    };

    if (!item.enabled) {
        res.status = ST_OFF;
        res.statusLabel = "OFF";
        res.detailLine = "Disattivata";
        return res;
    }

    if (item.intervalKm > 0 && item.lastKm >= 0 && odoValid) {
        res.kmActive = true;
        res.dueKm = item.lastKm + item.intervalKm;
        res.remKm = res.dueKm - odoNum;
        if (res.remKm <= 0) res.kmStatus = ST_DUE;
        else if (res.remKm <= item.warnKm) res.kmStatus = ST_SOON;
        else res.kmStatus = ST_OK;
    } else if (item.intervalKm > 0 && item.lastKm >= 0) {
        res.dueKm = item.lastKm + item.intervalKm;
    }

    if (item.intervalMonths > 0 && lastYmd !== null) {
        var dueY = addMonths(lastYmd, item.intervalMonths);
        res.dueDate = dueY ? dueY.str : "";
        if (hasToday && dueY) {
            res.dateActive = true;
            res.remDays = diffDays(todayYmd, dueY);
            if (res.remDays <= 0) res.dateStatus = ST_DUE;
            else if (res.remDays <= item.warnDays) res.dateStatus = ST_SOON;
            else res.dateStatus = ST_OK;
        } else {
            res.dateMissingClock = true;
        }
    }

    if (!res.kmActive && !res.dateActive) {
        res.status = ST_UNSET;
        res.statusLabel = "DA IMP.";
        if (res.dateMissingClock) {
            res.detailLine = "Data quadro non impostata";
        } else if (item.intervalKm === 0 && item.intervalMonths === 0) {
            res.detailLine = "Intervalli non impostati";
        } else {
            res.detailLine = "Imposta ultimo intervento";
        }
        return res;
    }

    res.status = Math.max(res.kmStatus, res.dateStatus);
    if (res.status === ST_DUE) res.statusLabel = "SCADUTA";
    else if (res.status === ST_SOON) res.statusLabel = "IMMINENTE";
    else res.statusLabel = "OK";

    // Pick primary urgent text (worst trigger, or km if tied)
    var kmWins = false;
    if (res.kmActive && !res.dateActive) {
        kmWins = true;
    } else if (!res.kmActive && res.dateActive) {
        kmWins = false;
    } else {
        if (res.kmStatus > res.dateStatus) kmWins = true;
        else if (res.dateStatus > res.kmStatus) kmWins = false;
        else kmWins = (res.remKm <= res.remDays * 40);
    }

    if (kmWins) {
        if (res.remKm <= 0) res.urgentShort = formatKm(res.remKm) + " km";
        else res.urgentShort = formatKm(res.remKm) + " km";
    } else {
        res.urgentShort = formatDaysShort(res.remDays);
    }

    // Score for sorting (lower = more urgent)
    if (kmWins) {
        res.urgencyScore = res.remKm;
    } else {
        res.urgencyScore = res.remDays * 40;
    }

    // Detail line showing all active trackers
    var dParts = [];
    if (res.kmActive) {
        if (res.remKm < 0) dParts.push("scad. " + formatKm(-res.remKm) + " km");
        else if (res.remKm === 0) dParts.push("0 km");
        else dParts.push(formatKm(res.remKm) + " km");
    }
    if (res.dateActive) {
        dParts.push(formatDaysShort(res.remDays));
    } else if (res.dateMissingClock) {
        dParts.push("data N/D");
    }
    res.detailLine = dParts.join("  \u2022  ");

    var nParts = [];
    if (res.dueKm >= 0) nParts.push(formatKm(res.dueKm) + " km");
    if (res.dueDate.length > 0) nParts.push(formatMonthYearIt(res.dueDate));
    res.nextDueLine = nParts.join("  \u2022  ");

    return res;
}

function compareUrgent(a, b) {
    if (a.status !== b.status) return b.status - a.status; // ST_DUE (4) before ST_SOON (3)
    if (a.urgencyScore !== b.urgencyScore) return a.urgencyScore - b.urgencyScore;
    return 0;
}

function compareListDisplay(a, b) {
    // DUE -> SOON -> OK -> UNSET -> OFF
    var rankMap = {};
    rankMap[ST_DUE] = 0;
    rankMap[ST_SOON] = 1;
    rankMap[ST_OK] = 2;
    rankMap[ST_UNSET] = 3;
    rankMap[ST_OFF] = 4;
    var ra = rankMap[a.status];
    var rb = rankMap[b.status];
    if (ra !== rb) return ra - rb;
    if (a.status === ST_DUE || a.status === ST_SOON || a.status === ST_OK) {
        if (a.urgencyScore !== b.urgencyScore) return a.urgencyScore - b.urgencyScore;
    }
    return 0;
}

function evaluateAll(curOdo, odoValid, g) {
    ensureInitialized();
    var today = getTodayYmd(g);
    var all = [];
    var urgent = [];
    var dueCount = 0;
    var soonCount = 0;
    var missingClockCount = 0;

    for (var i = 0; i < _items.length; i++) {
        var ev = evaluateItem(_items[i], curOdo, odoValid, today);
        all.push(ev);
        if (ev.dateMissingClock) missingClockCount++;
        if (ev.status === ST_DUE) {
            dueCount++;
            urgent.push(ev);
        } else if (ev.status === ST_SOON) {
            soonCount++;
            urgent.push(ev);
        }
    }

    urgent.sort(compareUrgent);

    var displayList = all.slice(0);
    displayList.sort(compareListDisplay);

    var hasAlert = urgent.length > 0;
    var isRed = dueCount > 0;

    var badgeText = "";
    var footerText = "";
    if (hasAlert) {
        if (urgent.length === 1) {
            badgeText = urgent[0].shortName + " " + urgent[0].urgentShort;
            footerText = "SERVICE: " + urgent[0].shortName + " (" + urgent[0].urgentShort + ")";
        } else {
            badgeText = urgent.length + " SCADENZE (" + urgent[0].shortName + " " + urgent[0].urgentShort + ")";
            footerText = "SERVICE (" + urgent.length + "): " + urgent[0].shortName + " " + urgent[0].urgentShort + "  \u2022  " + urgent[1].shortName + " " + urgent[1].urgentShort;
            if (urgent.length > 2) {
                footerText += "  +" + (urgent.length - 2);
            }
        }
    }

    var bannerItems = [];
    for (var b = 0; b < urgent.length && b < 3; b++) {
        bannerItems.push(urgent[b]);
    }

    return {
        revision: _revision,
        odoValid: !!odoValid,
        curOdo: odoValid ? Math.round(Number(curOdo) || 0) : -1,
        dateValid: today.valid,
        todayStr: today.str,
        todayIt: today.valid ? formatDateIt(today.str) : "DATA NON DISP.",
        items: all,
        displayList: displayList,
        urgentList: urgent,
        bannerItems: bannerItems,
        moreCount: urgent.length > 3 ? (urgent.length - 3) : 0,
        dueCount: dueCount,
        soonCount: soonCount,
        hasAlert: hasAlert,
        isRed: isRed,
        missingClock: !today.valid && missingClockCount > 0,
        badgeText: badgeText,
        footerText: footerText
    };
}
