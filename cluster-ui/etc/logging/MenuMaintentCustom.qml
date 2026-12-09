import QtQuick 2.12
import "qrc:/functions.js" as Funcs
import "MaintenanceState.js" as MaintState

// Drop-in replacement for qrc:/T507/menu/vehicles/maintent/MaintentPage.qml (500x720 panel)
// Full single-button BMW BC stalk navigation (short = next/+1, long = confirm/advance) + SWC + touch.
Item {
    id: maintMenu
    width: 500
    height: 720

    property int mIndex: 0
    property int mPressed: 0

    FontLoader { id: euroLoader; source: "file:///usr/share/fonts/EurostileLTW01-BoldEx2.ttf" }
    FontLoader { id: robotoLoader; source: "file:///usr/share/fonts/Roboto-Regular.ttf" }
    readonly property string fTitle: euroLoader.status === FontLoader.Ready ? euroLoader.name : "Eurostile"
    readonly property string fBody: robotoLoader.status === FontLoader.Ready ? robotoLoader.name : "Roboto"
    readonly property var g: (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.item) ? mGlobalId.item : null

    // "list" | "detail" | "edit" | "stock"
    property string viewMode: "list"
    property var evalSnap: null
    property int listIdx: 0
    property int detailIdx: 0
    property string selectedId: "oil"
    property var selectedEval: null

    // "lastKm" | "lastDate" | "intervalKm" | "intervalKmCustom" | "intervalMonths"
    property string editKind: ""
    property int presetIdx: 0

    // Digit/slot editor state (ES5 arrays)
    // lastKm: 4 digits (d0 d1 d2 . d3 00 km), cursor 0..3 = digits, 4=SALVA, 5=USA ODO, 6=CANCELLA, 7=ANNULLA
    // intervalKmCustom: 3 digits (d0 d1 d2 . 000 km), cursor 0..2 = digits, 3=SALVA, 4=ANNULLA
    // lastDate: 4 slots (g1 0..3, g2 0..9, m 1..12, anno 2020..2035), cursor 0..3 = slots, 4=SALVA, 5=OGGI, 6=CANCELLA, 7=ANNULLA
    property var editDigits: [0, 0, 0, 0]
    property int editCursor: 0
    property string toastText: ""
    property bool toastIsError: false

    readonly property var intervalKmPresets: [
        { val: 0,      label: "OFF (solo data)" },
        { val: 5000,   label: "5.000 km" },
        { val: 7500,   label: "7.500 km" },
        { val: 8000,   label: "8.000 km" },
        { val: 10000,  label: "10.000 km" },
        { val: 12000,  label: "12.000 km" },
        { val: 15000,  label: "15.000 km" },
        { val: 20000,  label: "20.000 km" },
        { val: 25000,  label: "25.000 km" },
        { val: 30000,  label: "30.000 km" },
        { val: 40000,  label: "40.000 km" },
        { val: 50000,  label: "50.000 km" },
        { val: 60000,  label: "60.000 km" },
        { val: 80000,  label: "80.000 km" },
        { val: 100000, label: "100.000 km" },
        { val: 120000, label: "120.000 km" },
        { val: -1,     label: "PERSONALIZZA..." },
        { val: -2,     label: "ANNULLA" }
    ]

    readonly property var intervalMonthPresets: [
        { val: 0,   label: "OFF (solo km)" },
        { val: 3,   label: "3 mesi" },
        { val: 6,   label: "6 mesi" },
        { val: 12,  label: "12 mesi (1 anno)" },
        { val: 18,  label: "18 mesi" },
        { val: 24,  label: "24 mesi (2 anni)" },
        { val: 36,  label: "36 mesi (3 anni)" },
        { val: 48,  label: "48 mesi (4 anni)" },
        { val: 60,  label: "60 mesi (5 anni)" },
        { val: 72,  label: "72 mesi (6 anni)" },
        { val: 84,  label: "84 mesi (7 anni)" },
        { val: 120, label: "120 mesi (10 anni)" },
        { val: -2,  label: "ANNULLA" }
    ]

    readonly property var warnKmChoices: [500, 1000, 1500, 2000, 3000, 5000]
    readonly property var warnDayChoices: [7, 15, 30, 45, 60]

    function curOdoValue() {
        if (!g) return 0;
        var raw = Number(g.odo);
        if (isNaN(raw) || raw === 0xFFFFFF || raw < 0 || raw >= 9999999) return -1;
        return Math.round(raw);
    }

    function curOdoValid() {
        return curOdoValue() >= 0;
    }

    function statusColor(st) {
        if (st === MaintState.ST_DUE) return "#EF4444";
        if (st === MaintState.ST_SOON) return "#F59E0B";
        if (st === MaintState.ST_OK) return "#22C55E";
        if (st === MaintState.ST_UNSET) return "#64748B";
        return "#334155";
    }

    function showToast(msg, isErr) {
        toastText = msg;
        toastIsError = !!isErr;
        toastTimer.restart();
    }

    function refreshSnapshot() {
        var odoVal = curOdoValue();
        var odoOk = odoVal >= 0;
        evalSnap = MaintState.evaluateAll(odoOk ? odoVal : 0, odoOk, g);
        if (evalSnap && evalSnap.items) {
            var found = null;
            for (var i = 0; i < evalSnap.items.length; i++) {
                if (evalSnap.items[i].id === selectedId) {
                    found = evalSnap.items[i];
                    break;
                }
            }
            selectedEval = found;
        }
    }

    function triggerBackupSave() {
        var ctrl = MaintState.getController();
        if (ctrl && typeof ctrl.runMaintUsb === "function") {
            ctrl.runMaintUsb("export", MaintState.serialize());
        }
    }

    // Build list view rows: 14 items + 4 utility actions
    readonly property var listEntries: {
        var rows = [];
        if (evalSnap && evalSnap.displayList) {
            for (var i = 0; i < evalSnap.displayList.length; i++) {
                rows.push({ kind: "item", ev: evalSnap.displayList[i] });
            }
        }
        rows.push({ kind: "import", label: "IMPORTA DA USB", sub: "/bmw-logs/manutenzioni.json" });
        rows.push({ kind: "export", label: "ESPORTA BACKUP USB", sub: "Salva su chiavetta e locale" });
        rows.push({ kind: "stock",  label: "MANUTENZIONE STOCK JLY", sub: "Apri menu originale JLY" });
        rows.push({ kind: "back",   label: "INDIETRO", sub: "" });
        return rows;
    }

    // Build detail view rows for selectedEval
    readonly property var detailEntries: {
        var ev = selectedEval;
        if (!ev) return [{ key: "back", label: "INDIETRO", value: "" }];
        var lastKmStr = (ev.lastKm >= 0) ? (MaintState.formatKm(ev.lastKm) + " km") : "Non imp.";
        var lastDateStr = (ev.lastDate && ev.lastDate.length > 0) ? MaintState.formatDateIt(ev.lastDate) : "Non imp.";
        var intKmStr = (ev.intervalKm > 0) ? (MaintState.formatKm(ev.intervalKm) + " km") : "OFF";
        var intMoStr = (ev.intervalMonths > 0) ? (ev.intervalMonths + " mesi") : "OFF";
        return [
            { key: "doneNow",        label: "ESEGUITA OGGI",  value: (curOdoValid() ? (MaintState.formatKm(curOdoValue()) + " km") : "Salva data") },
            { key: "lastKm",         label: "ULTIMO KM",      value: lastKmStr },
            { key: "lastDate",       label: "ULTIMA DATA",    value: lastDateStr },
            { key: "intervalKm",     label: "INTERVALLO KM",  value: intKmStr },
            { key: "intervalMonths", label: "INTERVALLO MESI",value: intMoStr },
            { key: "warnKm",         label: "PREAVVISO KM",   value: MaintState.formatKm(ev.warnKm) + " km" },
            { key: "warnDays",       label: "PREAVVISO GG",   value: ev.warnDays + " gg" },
            { key: "toggle",         label: "STATO VOCE",     value: ev.enabled ? "ATTIVA" : "DISATTIVA" },
            { key: "clear",          label: "AZZERA VOCE",    value: "Pulisci ultimo" },
            { key: "back",           label: "INDIETRO",       value: "" }
        ];
    }

    function openDetail(itemId) {
        selectedId = itemId;
        refreshSnapshot();
        detailIdx = 0;
        viewMode = "detail";
    }

    function startEditor(kind) {
        var it = MaintState.getItemById(selectedId);
        if (!it) return;
        editKind = kind;
        editCursor = 0;

        if (kind === "lastKm") {
            var baseKm = it.lastKm >= 0 ? it.lastKm : (curOdoValid() ? curOdoValue() : 240000);
            var h = Math.max(0, Math.min(9999, Math.round(baseKm / 100)));
            editDigits = [
                Math.floor(h / 1000) % 10,
                Math.floor(h / 100) % 10,
                Math.floor(h / 10) % 10,
                h % 10
            ];
            viewMode = "edit";
        } else if (kind === "intervalKmCustom") {
            var k = it.intervalKm > 0 ? Math.max(1, Math.min(999, Math.round(it.intervalKm / 1000))) : 10;
            editDigits = [
                Math.floor(k / 100) % 10,
                Math.floor(k / 10) % 10,
                k % 10,
                0
            ];
            viewMode = "edit";
        } else if (kind === "lastDate") {
            var ymd = MaintState.parseYmd(it.lastDate, 2020);
            if (!ymd) {
                var today = MaintState.getTodayYmd(g);
                if (today.valid) ymd = today;
                else ymd = { y: 2026, m: 12, d: 1 };
            }
            var yr = Math.max(2020, Math.min(2035, ymd.y));
            editDigits = [
                Math.floor(ymd.d / 10),
                ymd.d % 10,
                ymd.m,
                yr
            ];
            viewMode = "edit";
        } else if (kind === "intervalKm") {
            presetIdx = 0;
            for (var i = 0; i < intervalKmPresets.length; i++) {
                if (intervalKmPresets[i].val === it.intervalKm) {
                    presetIdx = i;
                    break;
                }
            }
            viewMode = "edit";
        } else if (kind === "intervalMonths") {
            presetIdx = 0;
            for (var j = 0; j < intervalMonthPresets.length; j++) {
                if (intervalMonthPresets[j].val === it.intervalMonths) {
                    presetIdx = j;
                    break;
                }
            }
            viewMode = "edit";
        }
    }

    function readTextFileSync(url) {
        try {
            var xhr = new XMLHttpRequest();
            xhr.open("GET", url, false);
            xhr.send();
            if (xhr.status === 200 || xhr.status === 0) {
                return xhr.responseText || "";
            }
        } catch (e) {}
        return "";
    }

    function startUsbImport() {
        var ctrl = MaintState.getController();
        if (!ctrl || typeof ctrl.runMaintUsb !== "function") {
            showToast("BACKEND NON PRONTO", true);
            return;
        }
        ctrl.runMaintUsb("stage", "");
        showToast("CERCO FILE USB...", false);
        usbImportTimer.restart();
    }

    function startUsbExport() {
        var ctrl = MaintState.getController();
        if (!ctrl || typeof ctrl.runMaintUsb !== "function") {
            showToast("BACKEND NON PRONTO", true);
            return;
        }
        ctrl.runMaintUsb("export", MaintState.serialize());
        usbExportTimer.restart();
    }

    Timer {
        id: usbImportTimer
        interval: 400
        repeat: false
        onTriggered: {
            var st = readTextFileSync("file:///tmp/maint_usb_status").replace(/^\s+|\s+$/g, "");
            if (st.indexOf("OK:") === 0) {
                var jsonTxt = readTextFileSync("file:///tmp/maint_usb_import.json");
                var res = MaintState.importJson(jsonTxt, Funcs);
                if (res && res.ok) {
                    refreshSnapshot();
                    showToast("IMPORTATE " + res.count + " VOCI", false);
                } else {
                    showToast((res && res.error) ? res.error.toUpperCase() : "ERRORE IMPORT", true);
                }
            } else if (st === "NO_USB") {
                showToast("CHIAVETTA USB NON TROVATA", true);
            } else if (st === "NO_FILE") {
                showToast("MANCA manutenzioni.json", true);
            } else {
                showToast("ERRORE LETTURA USB", true);
            }
        }
    }

    Timer {
        id: usbExportTimer
        interval: 400
        repeat: false
        onTriggered: {
            var st = readTextFileSync("file:///tmp/maint_usb_status").replace(/^\s+|\s+$/g, "");
            if (st === "OK_USB") showToast("BACKUP SALVATO SU USB", false);
            else if (st === "OK_LOCAL") showToast("SALVATO LOCALE (NO USB)", false);
            else showToast("ERRORE EXPORT", true);
        }
    }

    Timer {
        id: toastTimer
        interval: 2200
        repeat: false
        onTriggered: toastText = ""
    }

    function stepValue(dir) {
        if (viewMode === "list") {
            var n = listEntries.length;
            if (n === 0) return;
            listIdx = (listIdx + dir + n) % n;
        } else if (viewMode === "detail") {
            var dn = detailEntries.length;
            detailIdx = (detailIdx + dir + dn) % dn;
        } else if (viewMode === "edit") {
            if (editKind === "intervalKm") {
                var kn = intervalKmPresets.length;
                presetIdx = (presetIdx + dir + kn) % kn;
            } else if (editKind === "intervalMonths") {
                var mn = intervalMonthPresets.length;
                presetIdx = (presetIdx + dir + mn) % mn;
            } else if (editKind === "lastKm") {
                if (editCursor < 4) {
                    var arr = editDigits.slice(0);
                    arr[editCursor] = (arr[editCursor] + dir + 10) % 10;
                    editDigits = arr;
                } else {
                    // Action buttons: 4=SALVA, 5=USA ODO, 6=CANCELLA, 7=ANNULLA
                    var pos = editCursor - 4;
                    pos = (pos + dir + 4) % 4;
                    editCursor = 4 + pos;
                }
            } else if (editKind === "intervalKmCustom") {
                if (editCursor < 3) {
                    var arr2 = editDigits.slice(0);
                    arr2[editCursor] = (arr2[editCursor] + dir + 10) % 10;
                    editDigits = arr2;
                } else {
                    // Action buttons: 3=SALVA, 4=ANNULLA
                    editCursor = (editCursor === 3) ? 4 : 3;
                }
            } else if (editKind === "lastDate") {
                if (editCursor === 0) {
                    var arrD0 = editDigits.slice(0);
                    arrD0[0] = (arrD0[0] + dir + 4) % 4;
                    editDigits = arrD0;
                } else if (editCursor === 1) {
                    var arrD1 = editDigits.slice(0);
                    arrD1[1] = (arrD1[1] + dir + 10) % 10;
                    editDigits = arrD1;
                } else if (editCursor === 2) {
                    var arrD2 = editDigits.slice(0);
                    arrD2[2] = ((arrD2[2] - 1 + dir + 12) % 12) + 1;
                    editDigits = arrD2;
                } else if (editCursor === 3) {
                    var arrD3 = editDigits.slice(0);
                    var yOff = arrD3[3] - 2020;
                    yOff = (yOff + dir + 16) % 16; // 2020..2035
                    arrD3[3] = 2020 + yOff;
                    editDigits = arrD3;
                } else {
                    // Action buttons: 4=SALVA, 5=OGGI, 6=CANCELLA, 7=ANNULLA
                    var dPos = editCursor - 4;
                    dPos = (dPos + dir + 4) % 4;
                    editCursor = 4 + dPos;
                }
            }
        }
    }

    function commitLastKmEditor(val) {
        MaintState.updateItem(selectedId, { lastKm: val, enabled: true }, Funcs);
        refreshSnapshot();
        triggerBackupSave();
        viewMode = "detail";
        showToast(val >= 0 ? "KM AGGIORNATI" : "KM CANCELLATI", false);
    }

    function computeEditorLastKm() {
        return (editDigits[0] * 1000 + editDigits[1] * 100 + editDigits[2] * 10 + editDigits[3]) * 100;
    }

    function computeEditorDateYmd() {
        var yr = editDigits[3];
        var mo = editDigits[2];
        var rawDay = editDigits[0] * 10 + editDigits[1];
        var maxD = MaintState.daysInMonth(yr, mo);
        if (rawDay < 1) rawDay = 1;
        if (rawDay > maxD) rawDay = maxD;
        return String(yr) + "-" + MaintState.pad2(mo) + "-" + MaintState.pad2(rawDay);
    }

    function confirmCurrent() {
        if (viewMode === "list") {
            var row = listEntries[listIdx];
            if (!row) return;
            if (row.kind === "item") {
                openDetail(row.ev.id);
            } else if (row.kind === "import") {
                startUsbImport();
            } else if (row.kind === "export") {
                startUsbExport();
            } else if (row.kind === "stock") {
                viewMode = "stock";
            } else if (row.kind === "back") {
                if (g) g.menuPageIndex = 0;
            }
            return;
        }

        if (viewMode === "detail") {
            var dRow = detailEntries[detailIdx];
            if (!dRow) return;
            var it = MaintState.getItemById(selectedId);
            if (!it) return;

            if (dRow.key === "doneNow") {
                MaintState.markDoneNow(selectedId, curOdoValue(), curOdoValid(), g, Funcs);
                refreshSnapshot();
                triggerBackupSave();
                showToast("INTERVENTO REGISTRATO!", false);
            } else if (dRow.key === "lastKm" || dRow.key === "lastDate" || dRow.key === "intervalKm" || dRow.key === "intervalMonths") {
                startEditor(dRow.key);
            } else if (dRow.key === "warnKm") {
                var nextWk = warnKmChoices[0];
                for (var wi = 0; wi < warnKmChoices.length; wi++) {
                    if (warnKmChoices[wi] === it.warnKm) {
                        nextWk = warnKmChoices[(wi + 1) % warnKmChoices.length];
                        break;
                    }
                }
                MaintState.updateItem(selectedId, { warnKm: nextWk }, Funcs);
                refreshSnapshot();
                triggerBackupSave();
            } else if (dRow.key === "warnDays") {
                var nextWd = warnDayChoices[0];
                for (var di = 0; di < warnDayChoices.length; di++) {
                    if (warnDayChoices[di] === it.warnDays) {
                        nextWd = warnDayChoices[(di + 1) % warnDayChoices.length];
                        break;
                    }
                }
                MaintState.updateItem(selectedId, { warnDays: nextWd }, Funcs);
                refreshSnapshot();
                triggerBackupSave();
            } else if (dRow.key === "toggle") {
                MaintState.updateItem(selectedId, { enabled: !it.enabled }, Funcs);
                refreshSnapshot();
                triggerBackupSave();
                showToast(!it.enabled ? "VOCE ATTIVATA" : "VOCE DISATTIVATA", false);
            } else if (dRow.key === "clear") {
                MaintState.resetItem(selectedId, Funcs);
                refreshSnapshot();
                triggerBackupSave();
                showToast("ULTIMO INTERVALLO AZZERATO", false);
            } else if (dRow.key === "back") {
                viewMode = "list";
            }
            return;
        }

        if (viewMode === "edit") {
            if (editKind === "intervalKm") {
                var kp = intervalKmPresets[presetIdx];
                if (!kp) return;
                if (kp.val === -2) {
                    viewMode = "detail";
                } else if (kp.val === -1) {
                    startEditor("intervalKmCustom");
                } else {
                    MaintState.updateItem(selectedId, { intervalKm: kp.val }, Funcs);
                    refreshSnapshot();
                    triggerBackupSave();
                    viewMode = "detail";
                    showToast("INTERVALLO KM SALVATO", false);
                }
            } else if (editKind === "intervalMonths") {
                var mp = intervalMonthPresets[presetIdx];
                if (!mp) return;
                if (mp.val === -2) {
                    viewMode = "detail";
                } else {
                    MaintState.updateItem(selectedId, { intervalMonths: mp.val }, Funcs);
                    refreshSnapshot();
                    triggerBackupSave();
                    viewMode = "detail";
                    showToast("INTERVALLO MESI SALVATO", false);
                }
            } else if (editKind === "lastKm") {
                if (editCursor < 4) {
                    editCursor++;
                } else if (editCursor === 4) {
                    commitLastKmEditor(computeEditorLastKm());
                } else if (editCursor === 5) {
                    if (curOdoValid()) commitLastKmEditor(curOdoValue());
                    else showToast("ODO NON DISPONIBILE", true);
                } else if (editCursor === 6) {
                    commitLastKmEditor(-1);
                } else {
                    viewMode = "detail";
                }
            } else if (editKind === "intervalKmCustom") {
                if (editCursor < 3) {
                    editCursor++;
                } else if (editCursor === 3) {
                    var cKm = (editDigits[0] * 100 + editDigits[1] * 10 + editDigits[2]) * 1000;
                    MaintState.updateItem(selectedId, { intervalKm: cKm }, Funcs);
                    refreshSnapshot();
                    triggerBackupSave();
                    viewMode = "detail";
                    showToast("INTERVALLO SALVATO", false);
                } else {
                    viewMode = "detail";
                }
            } else if (editKind === "lastDate") {
                if (editCursor < 4) {
                    editCursor++;
                } else if (editCursor === 4) {
                    var strD = computeEditorDateYmd();
                    MaintState.updateItem(selectedId, { lastDate: strD, enabled: true }, Funcs);
                    refreshSnapshot();
                    triggerBackupSave();
                    viewMode = "detail";
                    showToast("DATA SALVATA", false);
                } else if (editCursor === 5) {
                    var td = MaintState.getTodayYmd(g);
                    if (td.valid) {
                        MaintState.updateItem(selectedId, { lastDate: td.str, enabled: true }, Funcs);
                        refreshSnapshot();
                        triggerBackupSave();
                        viewMode = "detail";
                        showToast("IMPOSTATA DATA OGGI", false);
                    } else {
                        showToast("DATA QUADRO NON IMPOSTATA", true);
                    }
                } else if (editCursor === 6) {
                    MaintState.updateItem(selectedId, { lastDate: "" }, Funcs);
                    refreshSnapshot();
                    triggerBackupSave();
                    viewMode = "detail";
                    showToast("DATA CANCELLATA", false);
                } else {
                    viewMode = "detail";
                }
            }
        }
    }

    function goBackStep() {
        if (viewMode === "stock") {
            viewMode = "list";
        } else if (viewMode === "edit") {
            viewMode = "detail";
        } else if (viewMode === "detail") {
            viewMode = "list";
        } else {
            if (g) g.menuPageIndex = 0;
        }
    }

    // -------------------------------------------------------------------------
    // Native ItemInfo-compatible key dispatcher (BC stalk + SWC)
    // -------------------------------------------------------------------------
    function key(keycode, state) {
        if (!g) return;
        if (viewMode === "stock") {
            if (keycode === g.swcHome && state === 0) {
                viewMode = "list";
                key_home(0);
                return;
            }
            if (stockLoader.item && typeof stockLoader.item.key === "function") {
                stockLoader.item.key(keycode, state);
                if (Number(g.menuPageIndex) === 0 && state === 0) {
                    viewMode = "list";
                }
                return;
            }
        }
        switch (keycode) {
        case g.swcHome:      key_home(state); break;
        case g.swcBack:      key_back(state); break;
        case g.swcUp:        key_up(state); break;
        case g.swcDown:      key_down(state); break;
        case g.swcLeft:      key_left(state); break;
        case g.swcRight:     key_right(state); break;
        case g.swcSingleUp:  key_back(state); break;
        case g.swcSingleDn:  key_modes(state); break;
        case g.swcModes:     key_modes(state); break;
        case g.swcEnter:     key_enter(state); break;
        }
    }

    function key_home(state) {
        if (state === 0 && g) {
            viewMode = "list";
            g.menuPageIndex = 0;
            g.menuBarItemIndex = 0;
            g.menuBarIndex = 0;
        }
    }

    function key_back(state) {
        if (state === 1) {
            mPressed = 1;
        } else if (state === 0 || state === 2) {
            mPressed = 0;
            goBackStep();
        }
    }

    function key_up(state) {
        if (state === 1) stepValue(-1);
    }

    function key_down(state) {
        if (state === 1) stepValue(1);
    }

    function key_left(state) {
        if (state === 1) {
            if (viewMode === "edit" && (editKind === "lastKm" || editKind === "lastDate" || editKind === "intervalKmCustom")) {
                if (editCursor > 0) editCursor--;
            } else {
                stepValue(-1);
            }
        }
    }

    function key_right(state) {
        if (state === 1) {
            if (viewMode === "edit" && editKind === "lastKm") {
                if (editCursor < 7) editCursor++;
            } else if (viewMode === "edit" && editKind === "lastDate") {
                if (editCursor < 7) editCursor++;
            } else if (viewMode === "edit" && editKind === "intervalKmCustom") {
                if (editCursor < 4) editCursor++;
            } else {
                stepValue(1);
            }
        }
    }

    function key_enter(state) {
        if (state === 1) {
            mPressed = 1;
        } else if (state === 0 && mPressed) {
            mPressed = 0;
            confirmCurrent();
        } else if (state === 2) {
            mPressed = 0;
            confirmCurrent();
        }
    }

    // Single-button BMW BC stalk navigation:
    // Short press = next / +1; Long press (state === 2) = confirm / advance cursor
    function key_modes(state) {
        if (state === 1) {
            mPressed = 1;
        } else if (state === 2) {
            mPressed = 0;
            confirmCurrent();
        } else if (state === 0) {
            if (mPressed) {
                mPressed = 0;
                stepValue(1);
            }
        }
    }

    Component.onCompleted: {
        refreshSnapshot();
    }

    // =========================================================================
    // HEADER (x: 56..444)
    // =========================================================================
    Item {
        visible: viewMode !== "stock"
        anchors.fill: parent

        Text {
            anchors.top: parent.top
            anchors.topMargin: 158
            anchors.horizontalCenter: parent.horizontalCenter
            width: 390
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: {
                if (viewMode === "list") return "MANUTENZIONI";
                if (viewMode === "detail" && selectedEval) return selectedEval.name.toUpperCase();
                if (editKind === "lastKm") return "ULTIMO KM";
                if (editKind === "lastDate") return "ULTIMA DATA";
                if (editKind === "intervalKm" || editKind === "intervalKmCustom") return "INTERVALLO KM";
                if (editKind === "intervalMonths") return "INTERVALLO MESI";
                return "MANUTENZIONI";
            }
            color: "#F8FAFC"
            font.family: fTitle
            font.pixelSize: viewMode === "list" ? 23 : 19
            font.letterSpacing: 1.2
        }

        // Sub-header status line
        Text {
            anchors.top: parent.top
            anchors.topMargin: 189
            anchors.horizontalCenter: parent.horizontalCenter
            width: 390
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: {
                if (viewMode === "list") {
                    var odoTxt = (evalSnap && evalSnap.odoValid) ? (MaintState.formatKm(evalSnap.curOdo) + " km") : "ODO ---";
                    var dtTxt = (evalSnap && evalSnap.dateValid) ? evalSnap.todayIt : "DATA NON DISP.";
                    return odoTxt + "  \u2022  " + dtTxt;
                }
                if (viewMode === "detail" && selectedEval) {
                    if (selectedEval.nextDueLine.length > 0) return "PROSSIMA: " + selectedEval.nextDueLine;
                    return selectedEval.detailLine;
                }
                if (selectedEval) return selectedEval.name;
                return "";
            }
            color: (viewMode === "list" && evalSnap && !evalSnap.dateValid) ? "#F59E0B" : "#94A3B8"
            font.family: fBody
            font.pixelSize: 13
        }

        // =====================================================================
        // VIEW 1: LIST
        // =====================================================================
        ListView {
            id: maintListView
            visible: viewMode === "list"
            x: 68; y: 218; width: 364; height: 332
            clip: true
            spacing: 7
            interactive: false
            currentIndex: listIdx
            preferredHighlightBegin: 76
            preferredHighlightEnd: 230
            highlightRangeMode: ListView.ApplyRange
            highlightMoveDuration: 150
            model: listEntries

            delegate: Item {
                width: 364
                height: modelData.kind === "item" ? 56 : 46
                property bool isFocused: (index === listIdx)

                Rectangle {
                    anchors.fill: parent
                    radius: 7
                    color: isFocused ? "#122134" : "#0C111B"
                    border.width: isFocused ? 2 : 1
                    border.color: {
                        if (!isFocused) return "#1E293B";
                        if (modelData.kind === "item") return statusColor(modelData.ev.status);
                        return "#00D4FF";
                    }

                    // Left color bar for maintenance items
                    Rectangle {
                        visible: modelData.kind === "item"
                        x: 5; y: 7; width: 5; height: parent.height - 14; radius: 2
                        color: modelData.kind === "item" ? statusColor(modelData.ev.status) : "transparent"
                    }

                    // Maintenance item row
                    Item {
                        visible: modelData.kind === "item"
                        anchors.fill: parent
                        anchors.leftMargin: 16; anchors.rightMargin: 10

                        Text {
                            x: 0; y: 7
                            width: 224
                            elide: Text.ElideRight
                            text: modelData.kind === "item" ? modelData.ev.name : ""
                            color: (modelData.kind === "item" && !modelData.ev.enabled) ? "#64748B" : "#F1F5F9"
                            font.family: fBody
                            font.pixelSize: 15
                            font.bold: isFocused
                        }

                        // Status badge on right
                        Rectangle {
                            anchors.right: parent.right; y: 6
                            height: 20; width: stLbl.implicitWidth + 12; radius: 4
                            color: "#090D16"
                            border.width: 1
                            border.color: modelData.kind === "item" ? statusColor(modelData.ev.status) : "#334155"
                            Text {
                                id: stLbl
                                anchors.centerIn: parent
                                text: modelData.kind === "item" ? modelData.ev.statusLabel : ""
                                color: modelData.kind === "item" ? statusColor(modelData.ev.status) : "#94A3B8"
                                font.family: fTitle
                                font.pixelSize: 10
                            }
                        }

                        Text {
                            x: 0; y: 31
                            width: parent.width
                            elide: Text.ElideRight
                            text: modelData.kind === "item" ? modelData.ev.detailLine : ""
                            color: {
                                if (modelData.kind !== "item") return "#94A3B8";
                                if (modelData.ev.status === MaintState.ST_DUE) return "#FCA5A5";
                                if (modelData.ev.status === MaintState.ST_SOON) return "#FDE68A";
                                return "#94A3B8";
                            }
                            font.family: fBody
                            font.pixelSize: 13
                        }
                    }

                    // Utility row
                    Item {
                        visible: modelData.kind !== "item"
                        anchors.fill: parent
                        anchors.leftMargin: 14; anchors.rightMargin: 14

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: modelData.sub.length > 0 ? -7 : 0
                            width: parent.width
                            horizontalAlignment: modelData.kind === "back" ? Text.AlignHCenter : Text.AlignLeft
                            text: modelData.label
                            color: isFocused ? "#FFFFFF" : (modelData.kind === "back" ? "#94A3B8" : "#CBD5E1")
                            font.family: fTitle
                            font.pixelSize: 14
                            font.letterSpacing: 0.8
                        }
                        Text {
                            visible: modelData.sub.length > 0
                            x: 0; y: 24; width: parent.width
                            elide: Text.ElideRight
                            text: modelData.sub
                            color: "#64748B"
                            font.family: fBody
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            listIdx = index;
                            confirmCurrent();
                        }
                    }
                }
            }
        }

        // Scrollbar for list
        Rectangle {
            visible: viewMode === "list"
            x: 440; y: 220; width: 4; height: 328; radius: 2
            color: "#1B2534"
            Rectangle {
                width: 4; radius: 2; color: "#00D4FF"
                height: Math.max(24, 328 / Math.max(1, listEntries.length))
                y: (328 - height) * (listIdx / Math.max(1, listEntries.length - 1))
            }
        }

        // =====================================================================
        // VIEW 2: DETAIL
        // =====================================================================
        ListView {
            id: detailListView
            visible: viewMode === "detail"
            x: 68; y: 218; width: 364; height: 332
            clip: true
            spacing: 7
            interactive: false
            currentIndex: detailIdx
            preferredHighlightBegin: 70
            preferredHighlightEnd: 240
            highlightRangeMode: ListView.ApplyRange
            highlightMoveDuration: 150
            model: detailEntries

            delegate: Item {
                width: 364; height: 46
                property bool isFocused: (index === detailIdx)
                property bool isDoneBtn: (modelData.key === "doneNow")

                Rectangle {
                    anchors.fill: parent
                    radius: 7
                    color: isDoneBtn ? (isFocused ? "#113825" : "#0B2418") : (isFocused ? "#122134" : "#0C111B")
                    border.width: isFocused ? 2 : 1
                    border.color: isDoneBtn ? (isFocused ? "#4ADE80" : "#166534") : (isFocused ? "#00D4FF" : "#1E293B")

                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        width: modelData.value.length > 0 ? 185 : 336
                        horizontalAlignment: modelData.key === "back" ? Text.AlignHCenter : Text.AlignLeft
                        elide: Text.ElideRight
                        text: modelData.label
                        color: isDoneBtn ? "#4ADE80" : (isFocused ? "#FFFFFF" : "#CBD5E1")
                        font.family: fTitle
                        font.pixelSize: 13
                    }

                    Text {
                        visible: modelData.value.length > 0
                        anchors.right: parent.right; anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        width: 145
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideRight
                        text: modelData.value
                        color: isDoneBtn ? "#86EFAC" : (isFocused ? "#38BDF8" : "#94A3B8")
                        font.family: fBody
                        font.pixelSize: 14
                        font.bold: isFocused
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            detailIdx = index;
                            confirmCurrent();
                        }
                    }
                }
            }
        }

        Rectangle {
            visible: viewMode === "detail"
            x: 440; y: 220; width: 4; height: 328; radius: 2
            color: "#1B2534"
            Rectangle {
                width: 4; radius: 2; color: "#00D4FF"
                height: Math.max(24, 328 / Math.max(1, detailEntries.length))
                y: (328 - height) * (detailIdx / Math.max(1, detailEntries.length - 1))
            }
        }

        // =====================================================================
        // VIEW 3A: PRESET LIST EDITORS (intervalKm / intervalMonths)
        // =====================================================================
        ListView {
            visible: viewMode === "edit" && (editKind === "intervalKm" || editKind === "intervalMonths")
            x: 68; y: 218; width: 364; height: 332
            clip: true
            spacing: 7
            interactive: false
            currentIndex: presetIdx
            preferredHighlightBegin: 70
            preferredHighlightEnd: 240
            highlightRangeMode: ListView.ApplyRange
            highlightMoveDuration: 150
            model: editKind === "intervalKm" ? intervalKmPresets : intervalMonthPresets

            delegate: Rectangle {
                width: 364; height: 44; radius: 7
                property bool isFocused: (index === presetIdx)
                color: isFocused ? "#122134" : "#0C111B"
                border.width: isFocused ? 2 : 1
                border.color: isFocused ? "#00D4FF" : "#1E293B"

                Text {
                    anchors.centerIn: parent
                    text: modelData.label
                    color: isFocused ? "#FFFFFF" : "#CBD5E1"
                    font.family: fTitle
                    font.pixelSize: 15
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        presetIdx = index;
                        confirmCurrent();
                    }
                }
            }
        }

        // =====================================================================
        // VIEW 3B: DIGIT / DATE EDITORS (lastKm, intervalKmCustom, lastDate)
        // =====================================================================
        Item {
            visible: viewMode === "edit" && (editKind === "lastKm" || editKind === "intervalKmCustom" || editKind === "lastDate")
            x: 58; y: 224; width: 384; height: 326

            // Live formatted preview box
            Rectangle {
                x: 10; y: 4; width: 364; height: 50; radius: 8
                color: "#090F1A"; border.width: 1; border.color: "#1E3A5F"
                Text {
                    anchors.centerIn: parent
                    text: {
                        if (editKind === "lastKm") return MaintState.formatKm(computeEditorLastKm()) + " km";
                        if (editKind === "intervalKmCustom") {
                            var ck = (editDigits[0] * 100 + editDigits[1] * 10 + editDigits[2]) * 1000;
                            return MaintState.formatKm(ck) + " km";
                        }
                        return MaintState.formatDateIt(computeEditorDateYmd());
                    }
                    color: "#38BDF8"
                    font.family: fTitle
                    font.pixelSize: 22
                    font.letterSpacing: 1.5
                }
            }

            // Digit boxes for lastKm (d0 d1 d2 . d3 00)
            Row {
                visible: editKind === "lastKm"
                anchors.horizontalCenter: parent.horizontalCenter
                y: 72
                spacing: 8

                Repeater {
                    model: 4
                    Row {
                        spacing: 8
                        Rectangle {
                            width: 48; height: 64; radius: 8
                            property bool active: (editCursor === index)
                            color: active ? "#14304F" : "#0D1422"
                            border.width: active ? 2 : 1
                            border.color: active ? "#00D4FF" : "#263449"
                            Text {
                                anchors.centerIn: parent
                                text: String(editDigits[index])
                                color: active ? "#FFFFFF" : "#CBD5E1"
                                font.family: fTitle; font.pixelSize: 28
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    editCursor = index;
                                    stepValue(1);
                                }
                            }
                        }
                        Text {
                            visible: index === 2
                            anchors.verticalCenter: parent.verticalCenter
                            text: "."; color: "#64748B"; font.family: fTitle; font.pixelSize: 28
                        }
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "00"; color: "#64748B"; font.family: fTitle; font.pixelSize: 24
                }
            }

            // Digit boxes for intervalKmCustom (d0 d1 d2 . 000)
            Row {
                visible: editKind === "intervalKmCustom"
                anchors.horizontalCenter: parent.horizontalCenter
                y: 72
                spacing: 8

                Repeater {
                    model: 3
                    Rectangle {
                        width: 54; height: 64; radius: 8
                        property bool active: (editCursor === index)
                        color: active ? "#14304F" : "#0D1422"
                        border.width: active ? 2 : 1
                        border.color: active ? "#00D4FF" : "#263449"
                        Text {
                            anchors.centerIn: parent
                            text: String(editDigits[index])
                            color: active ? "#FFFFFF" : "#CBD5E1"
                            font.family: fTitle; font.pixelSize: 28
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                editCursor = index;
                                stepValue(1);
                            }
                        }
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: ".000"; color: "#64748B"; font.family: fTitle; font.pixelSize: 24
                }
            }

            // Slot boxes for lastDate (G1 G2 / MM / ANNO)
            Row {
                visible: editKind === "lastDate"
                anchors.horizontalCenter: parent.horizontalCenter
                y: 72
                spacing: 6

                Repeater {
                    model: [
                        { idx: 0, w: 46, lbl: "GG" },
                        { idx: 1, w: 46, lbl: "GG" },
                        { idx: 2, w: 64, lbl: "MM" },
                        { idx: 3, w: 94, lbl: "ANNO" }
                    ]
                    Row {
                        spacing: 6
                        Rectangle {
                            width: modelData.w; height: 64; radius: 8
                            property bool active: (editCursor === modelData.idx)
                            color: active ? "#14304F" : "#0D1422"
                            border.width: active ? 2 : 1
                            border.color: active ? "#00D4FF" : "#263449"
                            Text {
                                anchors.centerIn: parent
                                text: modelData.idx === 2 ? MaintState.pad2(editDigits[2]) : String(editDigits[modelData.idx])
                                color: active ? "#FFFFFF" : "#CBD5E1"
                                font.family: fTitle; font.pixelSize: modelData.idx === 3 ? 22 : 26
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    editCursor = modelData.idx;
                                    stepValue(1);
                                }
                            }
                        }
                        Text {
                            visible: modelData.idx === 1 || modelData.idx === 2
                            anchors.verticalCenter: parent.verticalCenter
                            text: "/"; color: "#64748B"; font.family: fTitle; font.pixelSize: 24
                        }
                    }
                }
            }

            // Action buttons below digit/date slots
            Column {
                x: 24; y: 158; width: 336; spacing: 8

                Repeater {
                    model: {
                        if (editKind === "lastKm") {
                            return [
                                { cur: 4, label: "SALVA", green: true },
                                { cur: 5, label: "USA ODO ATTUALE (" + (curOdoValid() ? MaintState.formatKm(curOdoValue()) : "--") + ")", green: false },
                                { cur: 6, label: "CANCELLA KM", green: false },
                                { cur: 7, label: "ANNULLA", green: false }
                            ];
                        }
                        if (editKind === "lastDate") {
                            return [
                                { cur: 4, label: "SALVA DATA", green: true },
                                { cur: 5, label: "USA DATA OGGI", green: false },
                                { cur: 6, label: "CANCELLA DATA", green: false },
                                { cur: 7, label: "ANNULLA", green: false }
                            ];
                        }
                        return [
                            { cur: 3, label: "SALVA INTERVALLO", green: true },
                            { cur: 4, label: "ANNULLA", green: false }
                        ];
                    }

                    Rectangle {
                        width: 336; height: 36; radius: 6
                        property bool active: (editCursor === modelData.cur)
                        color: modelData.green ? (active ? "#15472D" : "#0C291A") : (active ? "#122134" : "#0C111B")
                        border.width: active ? 2 : 1
                        border.color: modelData.green ? (active ? "#4ADE80" : "#166534") : (active ? "#00D4FF" : "#1E293B")

                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            color: modelData.green ? "#4ADE80" : (active ? "#FFFFFF" : "#CBD5E1")
                            font.family: fTitle; font.pixelSize: 13
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                editCursor = modelData.cur;
                                confirmCurrent();
                            }
                        }
                    }
                }
            }
        }

        // Toast notification pill
        Rectangle {
            visible: toastText.length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            y: 554; height: 28; width: toastLbl.implicitWidth + 24; radius: 6
            color: toastIsError ? "#3B0D11" : "#0E2F1E"
            border.width: 1; border.color: toastIsError ? "#EF4444" : "#22C55E"
            Text {
                id: toastLbl
                anchors.centerIn: parent
                text: toastText
                color: toastIsError ? "#FCA5A5" : "#4ADE80"
                font.family: fTitle; font.pixelSize: 12
            }
        }

        // Bottom BC stalk hint
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 590
            width: 400
            horizontalAlignment: Text.AlignHCenter
            text: {
                if (viewMode === "edit" && (editKind === "lastKm" || editKind === "lastDate" || editKind === "intervalKmCustom")) {
                    return "BC BREVE: +1  \u2022  BC LUNGO: AVANTI / OK";
                }
                return "BC BREVE: SCORRI  \u2022  BC LUNGO: APRI / OK";
            }
            color: "#64748B"
            font.family: fTitle
            font.pixelSize: 12
        }
    }

    // =========================================================================
    // VIEW 4: STOCK JLY MAINTENANCE FALLBACK
    // =========================================================================
    Loader {
        id: stockLoader
        anchors.fill: parent
        active: viewMode === "stock"
        source: active ? "qrc:/T507/menu/vehicles/maintent/MaintentPage.qml" : ""
    }
}
