// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)

import QtQuick 2.12
import "qrc:/functions.js" as Funcs
import "LoggingState.js" as LoggingState
import "MaintenanceState.js" as MaintState
import "WheelInput.js" as WheelInput

// Isolated, zero-lag bootstrap loaded from /etc/common/SerialNumber.qml.
// Discovers the live Dashboard root & VehiclePage menu without touching Launcher binary.
// IMPORTANT: Never double-visit Loader.item (which is already in Loader.children),
// never walk the entire Window tree on timers, and never keep timers running at idle.
Item {
    id: bootstrap
    visible: false
    width: 0
    height: 0

    property int selectedStyle: 99
    function selectStyle(id) {
        selectedStyle = id;
        try {
            Funcs.setProperty("clusterStyleId", id);
        } catch (e) {
            console.log("[LoggingBootstrap] style save error:", e);
        }
    }

    property int loggingEnabled: 0
    property var dashboardRoot: null
    property var stockDashLoader: null
    property var drivingInfoLoader: null
    property var menuBarLoader: null
    property var loggingOverlay: null
    property var maintOverlay: null
    property var maintEval: null
    property int lastMaintOdo: -1
    property string lastMaintDateKey: ""
    property var numericReadoutComp: null
    property var colorBarComp: null
    property var inlineBarComp: null
    property int discoveryTries: 0
    property int gaugeScanCount: 0
    property bool vehiclePageHooked: false
    property bool prevEngineRunning: false
    property int dmeFixTicks: 0
    property bool obdStartedOnce: false
    property double lastObdStartMs: 0
    property string shellBackendKind: "none"
    property int shellStartCount: 0
    // Safety gate: RAM address 0x200016D2 is verified ONLY on MCU jly_can_1261_1297.250523_v20.bin.
    // Keep false unless explicitly overriding after verifying your own MCU binary.
    property bool forceDmeRamFix: false

    // 4x DSC button toggle (PT-CAN 0x3A7 -> g.driverMode: 7=TRACTION, 8=DSC OFF).
    // 4 presses return the car to its exact starting DSC state and toggle LOGGING ON/OFF.
    property int prevDriverMode: -1
    property int dscClickCount: 0
    property double dscFirstClickMs: 0
    property double dscLastClickMs: 0
    property double dscLastEventMs: 0
    property double dscCooldownUntilMs: 0
    readonly property int dscTargetClicks: 4
    readonly property int dscMinGapMs: 120
    readonly property int dscStepMaxMs: 2200
    readonly property int dscTotalMaxMs: 6500
    readonly property int dscCooldownMs: 2000

    readonly property var g: (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.item) ? mGlobalId.item : null

    onGChanged: {
        if (g && prevDriverMode < 0) {
            var initMode = Number(g.driverMode);
            if (!isNaN(initMode)) prevDriverMode = initMode;
        }
    }

    function resetDscGesture() {
        dscClickCount = 0;
        dscFirstClickMs = 0;
        dscLastClickMs = 0;
        dscLastEventMs = 0;
    }

    function toggleLoggingFromDsc() {
        var nextOn = (loggingEnabled !== 1);
        console.log("[LoggingBootstrap] 4x DSC toggle -> LOGGING " + (nextOn ? "ON" : "OFF"));
        if (nextOn) LoggingState.selectStyle(99);
        else LoggingState.setEnabled(false);
        if (nextOn) runBeepScript("play", "4x DSC confirm");
        if (g) {
            if (nextOn) {
                g.map = 0;
            }
            if (Number(g.menuBarIndex) !== 0) {
                g.menuPageIndex = 0;
                g.menuBarItemIndex = 0;
                g.menuBarIndex = 0;
            }
        }
    }

    function handleDriverModeChange() {
        if (!g) return;
        var cur = Number(g.driverMode);
        if (isNaN(cur)) return;

        // Before splash finishes or before baseline is captured, track state only
        if (prevDriverMode < 0 || Number(g.splashEnd) === 0) {
            prevDriverMode = cur;
            resetDscGesture();
            return;
        }
        if (cur === prevDriverMode) return;

        var prev = prevDriverMode;
        prevDriverMode = cur;

        // Ignore transitions to/from invalid mode 0 (boot/sleep/CAN timeout)
        if (prev === 0 || cur === 0) {
            resetDscGesture();
            return;
        }

        // Only transitions involving TRACTION (7) or DSC OFF (8) come from the DSC button
        var involvesDsc = (prev === 7 || prev === 8 || cur === 7 || cur === 8);
        if (!involvesDsc) {
            resetDscGesture();
            return;
        }

        var now = Date.now();
        if (dscCooldownUntilMs > 0) {
            if (dscCooldownUntilMs - now > dscCooldownMs + 1000) {
                dscCooldownUntilMs = 0;
            } else if (now < dscCooldownUntilMs) {
                return;
            }
        }

        if (dscClickCount > 0) {
            var dtEvent = now - dscLastEventMs;
            var dtStep = now - dscLastClickMs;
            var dtTotal = now - dscFirstClickMs;
            if (dtEvent >= 0 && dtEvent < dscMinGapMs) {
                dscLastEventMs = now;
                return;
            }
            if (dtStep < 0 || dtTotal < 0 || dtStep > dscStepMaxMs || dtTotal > dscTotalMaxMs) {
                dscClickCount = 1;
                dscFirstClickMs = now;
                dscLastClickMs = now;
                dscLastEventMs = now;
                return;
            }
            dscClickCount++;
            dscLastClickMs = now;
            dscLastEventMs = now;
        } else {
            dscClickCount = 1;
            dscFirstClickMs = now;
            dscLastClickMs = now;
            dscLastEventMs = now;
        }

        console.log("[LoggingBootstrap] DSC gesture " + dscClickCount + "/" + dscTargetClicks + " (" + prev + "->" + cur + ")");

        if (dscClickCount >= dscTargetClicks) {
            resetDscGesture();
            dscCooldownUntilMs = now + dscCooldownMs;
            toggleLoggingFromDsc();
        }
    }

    // Resolve the live C++ VehicleEvent backend:
    // 1) g.videoOutput (set directly to mHandleId by VehicleEvent.qml — always visible via g!)
    // 2) mEventHandleId.item (fallback)
    function getShellBackend() {
        try {
            if (g && g.videoOutput && g.videoOutput.shell) {
                shellBackendKind = "vout";
                return g.videoOutput;
            }
        } catch (e) {}
        try {
            if (typeof mEventHandleId !== "undefined" && mEventHandleId && mEventHandleId.item && mEventHandleId.item.shell) {
                shellBackendKind = "ev";
                return mEventHandleId.item;
            }
        } catch (e) {}
        shellBackendKind = "none";
        return null;
    }

    function isVerifiedMcuForDmeFix() {
        if (forceDmeRamFix) return true;
        var ver = "";
        try {
            if (g && g.mcuVersion !== undefined && g.mcuVersion !== null) {
                ver = String(g.mcuVersion);
            }
        } catch (e) {
            console.log("[LoggingBootstrap] DME_FIX error reading mcuVersion:", e);
            return false;
        }
        if (!ver) return false;
        // Require build date token ("250523" / "May 23 2025") paired with F10 model/version token.
        var hasBuildDate = (ver.indexOf("250523") !== -1) || (ver.indexOf("May 23 2025") !== -1);
        var hasModelVer = (ver.indexOf("1261") !== -1) || (ver.indexOf("Jly Bmwf10 v1.2") !== -1) || (ver.indexOf("JLY@BWM.1261.V10") !== -1);
        return hasBuildDate && hasModelVer;
    }

    // Reinforce MCU 0x6F1 Clear-DTC suppressor (sets SRAM 0x200016D2 = 0x17) on boot,
    // ACC wake, and engine crank/start (before the +10.3s ZGM 6F0 window).
    // Strictly gated to verified MCU firmware versions so other MCUs are never written at a wrong SRAM offset.
    function sendDmeFix(reason) {
        if (!isVerifiedMcuForDmeFix()) {
            var verStr = "unknown";
            try {
                if (g && g.mcuVersion !== undefined && g.mcuVersion !== null) {
                    verStr = String(g.mcuVersion);
                }
            } catch (e) {
                console.log("[LoggingBootstrap] DME_FIX err reading mcuVersion:", e);
            }
            console.log("[LoggingBootstrap] DME_FIX skipped: unverified MCU version (" + verStr + ")");
            return;
        }
        var sent = false;
        try {
            if (g && g.videoOutput && g.videoOutput.setShellCmd) {
                g.videoOutput.setShellCmd("mmw u8 200016D2 17.shell");
                console.log("[LoggingBootstrap] DME_FIX via vout (" + reason + ")");
                sent = true;
            }
        } catch (e) {
            console.log("[LoggingBootstrap] DME_FIX vout err:", e);
        }
        if (sent) return;
        try {
            if (typeof mEventHandleId !== "undefined" && mEventHandleId && mEventHandleId.item && mEventHandleId.item.setShellCmdFile) {
                mEventHandleId.item.setShellCmdFile("mmw u8 200016D2 17.shell");
                console.log("[LoggingBootstrap] DME_FIX via ev (" + reason + ")");
                sent = true;
            }
        } catch (e) {
            console.log("[LoggingBootstrap] DME_FIX ev err:", e);
        }
        if (!sent) {
            console.log("[LoggingBootstrap] DME_FIX skipped: shell backend not ready (" + reason + ")");
        }
    }

    // v4.5 SHIFT beep: /etc/logging/shift_beep.sh plays in background and returns at once.
    property bool audioProbeDone: false
    function runBeepScript(action, reason) {
        var backend = getShellBackend();
        if (!backend) return false;
        try {
            backend.shell("/bin/sh /etc/logging/shift_beep.sh " + action);
            console.log("[LoggingBootstrap] shift_beep " + action + " (" + reason + ")");
            return true;
        } catch (e) {
            console.log("[LoggingBootstrap] shift_beep err:", e);
            return false;
        }
    }

    Timer {
        id: audioProbeTimer
        interval: 2500
        repeat: false
        onTriggered: runBeepScript("probe", "first LOGGING start")
    }

    function runMaintUsb(action, payloadStr) {
        var backend = getShellBackend();
        if (!backend) return false;
        try {
            if (action === "export") {
                var cleanJson = String(payloadStr || "").replace(/'/g, "");
                backend.shell("/bin/sh /etc/logging/maint_usb.sh export '" + cleanJson + "'");
            } else {
                backend.shell("/bin/sh /etc/logging/maint_usb.sh " + action);
            }
            return true;
        } catch (e) {
            console.log("[LoggingBootstrap] maint_usb err:", e);
            return false;
        }
    }

    function inquireStockMaint() {
        if (MaintState.isOilSyncedFromMcu()) return;
        try {
            if (typeof mEventHandleId !== "undefined" && mEventHandleId && mEventHandleId.item && typeof mEventHandleId.item.maintenacneInquire === "function") {
                mEventHandleId.item.maintenacneInquire();
                console.log("[LoggingBootstrap] stock maintenacneInquire sent");
            }
        } catch (e) {}
    }

    function refreshMaintenance(force) {
        var rawOdo = g ? Number(g.odo) : 0xFFFFFF;
        var odoValid = !isNaN(rawOdo) && rawOdo !== 0xFFFFFF && rawOdo >= 0 && rawOdo < 9999999;
        var odoInt = odoValid ? Math.round(rawOdo) : -1;
        if (odoValid && !MaintState.isOilSyncedFromMcu()) {
            if (MaintState.syncOilFromStockMcu(g, odoInt, true, Funcs)) {
                force = true;
            }
        }
        var dKey = (g && g.rtcDate) ? String(g.rtcDate) : "";
        if (!force && maintEval !== null && odoInt === lastMaintOdo && dKey === lastMaintDateKey) {
            return;
        }
        lastMaintOdo = odoInt;
        lastMaintDateKey = dKey;
        maintEval = MaintState.evaluateAll(odoValid ? odoInt : 0, odoValid, g);
    }

    function controlObdDaemon(enable) {
        var backend = getShellBackend();
        if (!backend) {
            console.log("[LoggingBootstrap] obd_ctl deferred (backend not ready yet)");
            return false;
        }
        try {
            var act = enable ? "start" : "stop";
            // Run WITHOUT trailing '&' inside VehicleEvent's dedicated shell::run() QThread:
            // 'stop' completes synchronously (~0.3s) BEFORE any subsequent 'start' runs,
            // preventing stop/start killall races; 'start' forks daemon+wifi in ~30ms.
            backend.shell("/bin/sh /etc/logging/obd_ctl.sh " + act);
            if (enable) {
                if (!audioProbeDone) {
                    audioProbeDone = true;
                    audioProbeTimer.restart();
                }
                obdStartedOnce = true;
                lastObdStartMs = Date.now();
                shellStartCount++;
            } else {
                obdStartedOnce = false;
            }
            console.log("[LoggingBootstrap] obd_ctl.sh " + act + " via " + shellBackendKind);
            return true;
        } catch (e) {
            console.log("[LoggingBootstrap] obd_ctl err:", e);
            return false;
        }
    }

    function applyLoggingEnabled(val) {
        var v = val ? 1 : 0;
        loggingEnabled = v;
        try {
            Funcs.setProperty("loggingThemeEnabled", v);
        } catch (e) {
            console.log("[LoggingBootstrap] setProperty err:", e);
        }
        controlObdDaemon(v === 1);
        if (v === 1 && !dashboardRoot) {
            discoverDashboard();
        }
        if (v === 1 && !loggingOverlay && dashboardRoot) {
            attachLoggingOverlay();
        }
        adjustDashboardZOrder();
        if (v === 0) {
            gaugeScanCount = 0;
            gaugeEnhanceTimer.restart();
        }
    }

    function findTopRoot() {
        try {
            if (typeof window !== "undefined" && window && window.contentItem)
                return window.contentItem;
        } catch (e) {}
        try {
            if (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.parent) {
                var p = mGlobalId.parent;
                var g0 = 0;
                while (p && p.parent && g0 < 20) {
                    p = p.parent;
                    g0++;
                }
                if (p) return p;
            }
        } catch (e) {}
        var cur = bootstrap;
        var guard = 0;
        while (cur && cur.parent && guard < 20) {
            cur = cur.parent;
            guard++;
        }
        return cur;
    }

    // Safe single-visit tree finder (never double-visits Loader.item, hard node cap)
    function walkFind(node, predicate, depth, budget) {
        if (!node || depth > 10 || budget.n <= 0) return null;
        if (node === loggingOverlay) return null;
        budget.n--;
        try {
            if (predicate(node)) return node;
        } catch (e) {}

        var ch = null;
        try { ch = node.children; } catch (e) { ch = null; }
        var sawItem = false;
        var itemObj = null;
        try { itemObj = (node.item && node.item !== node) ? node.item : null; } catch (e) { itemObj = null; }

        if (ch && ch.length) {
            for (var i = 0; i < ch.length; i++) {
                var c = ch[i];
                if (!c) continue;
                if (itemObj && c === itemObj) sawItem = true;
                var hit = walkFind(c, predicate, depth + 1, budget);
                if (hit) return hit;
                if (budget.n <= 0) return null;
            }
        }
        if (itemObj && !sawItem && budget.n > 0) {
            return walkFind(itemObj, predicate, depth + 1, budget);
        }
        return null;
    }

    // Safe single-visit collector (never double-visits Loader.item or contentItem, hard node cap)
    function walkAll(node, predicate, out, depth, budget) {
        if (!node || depth > 14 || budget.n <= 0) return;
        if (node === loggingOverlay) return;
        if (node.isLoggingInlineBar === true || node.isLoggingNumericOverlay === true || node.isLoggingBarOverlay === true) return;
        budget.n--;

        try {
            if (predicate(node)) out.push(node);
        } catch (e) {}

        var ch = null;
        try { ch = node.children; } catch (e) { ch = null; }
        var itemObj = null;
        var contentObj = null;
        try { itemObj = (node.item && node.item !== node) ? node.item : null; } catch (e) { itemObj = null; }
        try { contentObj = (node.contentItem && node.contentItem !== node) ? node.contentItem : null; } catch (e) { contentObj = null; }

        var sawItem = false;
        var sawContent = false;
        if (ch && ch.length) {
            for (var i = 0; i < ch.length; i++) {
                var c = ch[i];
                if (!c) continue;
                if (itemObj && c === itemObj) sawItem = true;
                if (contentObj && c === contentObj) sawContent = true;
                walkAll(c, predicate, out, depth + 1, budget);
                if (budget.n <= 0) return;
            }
        }
        if (itemObj && !sawItem && budget.n > 0) {
            walkAll(itemObj, predicate, out, depth + 1, budget);
        }
        if (contentObj && !sawContent && contentObj !== itemObj && budget.n > 0) {
            walkAll(contentObj, predicate, out, depth + 1, budget);
        }
    }

    function detectGaugeKind(gaugeItem, fallbackIdx) {
        if (!gaugeItem) return "";
        var found = "";
        var nodes = [];
        walkAll(gaugeItem, function(n) {
            return n && n.source !== undefined;
        }, nodes, 0, { n: 80 });
        for (var i = 0; i < nodes.length; i++) {
            var src = "";
            try { src = String(nodes[i].source); } catch (e) { src = ""; }
            if (src.indexOf("power_recovery_battery") >= 0) return "";
            if (src.indexOf("OilTempIndicator") >= 0) { found = "oil"; break; }
            if (src.indexOf("WaterTempIndicator") >= 0) { found = "water"; break; }
            if (src.indexOf("oil_pressure") >= 0) { found = "oilpres"; break; }
            if (src.indexOf("battery_") >= 0) { found = "battery"; break; }
        }
        if (found.length > 0) return found;
        if (fallbackIdx === 0) return "battery";
        if (fallbackIdx === 1) return "oil";
        if (fallbackIdx === 2) return "oilpres";
        if (fallbackIdx === 3) return "water";
        return "";
    }

    function hasNumericOverlay(gaugeItem) {
        if (!gaugeItem || !gaugeItem.children) return false;
        for (var i = 0; i < gaugeItem.children.length; i++) {
            var c = gaugeItem.children[i];
            if (c && c.isLoggingNumericOverlay === true) return true;
        }
        return false;
    }

    function hasColorBarOverlay(barHost) {
        if (!barHost || !barHost.children) return false;
        for (var i = 0; i < barHost.children.length; i++) {
            var c = barHost.children[i];
            if (c && c.isLoggingBarOverlay === true) return true;
        }
        return false;
    }

    function hasInlineBarOverlay(rtItem) {
        if (!rtItem || !rtItem.children) return false;
        for (var i = 0; i < rtItem.children.length; i++) {
            var c = rtItem.children[i];
            if (c && c.isLoggingInlineBar === true) return true;
        }
        return false;
    }

    function attachThermalColorBar(gauge, kind) {
        if (kind !== "oil" && kind !== "water") return;
        if (!colorBarComp) {
            colorBarComp = Qt.createComponent("file:///etc/logging/GaugeColorBar.qml");
        }
        if (!colorBarComp || colorBarComp.status !== Component.Ready) return;

        var barHost = null;
        for (var i = 0; i < gauge.children.length; i++) {
            var ch = gauge.children[i];
            if (ch && ch.width >= 300 && ch.width <= 360 && ch.height >= 16 && ch.height <= 26) {
                barHost = ch;
                break;
            }
        }
        if (!barHost || hasColorBarOverlay(barHost)) return;

        var tBars = 4, bW = 70, bH = 20, bSp = 6, bSk = 10;
        for (var j = 0; j < barHost.children.length; j++) {
            var sub = barHost.children[j];
            if (!sub) continue;
            if (sub.totalBars !== undefined && sub.barWidth !== undefined) {
                tBars = Number(sub.totalBars) || 4;
                bW = Number(sub.barWidth) || 70;
                bH = Number(sub.barHeight) || 20;
                bSp = Number(sub.spacing) || 6;
                bSk = Number(sub.skewX) || 10;
            }
            if (sub.maskSource !== undefined) {
                sub.visible = false;
            }
        }

        colorBarComp.createObject(barHost, {
            "gaugeItem": gauge,
            "gaugeKind": kind,
            "totalBars": tBars,
            "barWidth": bW,
            "barHeight": bH,
            "spacing": bSp,
            "skewX": bSk,
            "z": 20
        });
    }

    // Scoped ONLY to DrivingInfo.qml (0x7c18c0, which owns LeftInfo.qml + RightInfo.qml -> RunTimeInfoItem & m3/common/RunTimeInfo).
    // Scans each direct child with its OWN budget (LeftInfo FIRST!) so mRightInfoId's 12-page SwipeView
    // can NEVER starve mLeftInfoId! Single-visit only, < 0.5 ms total, ZERO lag.
    function enhanceRunTimeGauges() {
        if (!dashboardRoot || loggingEnabled === 1) return false;
        if (!drivingInfoLoader) adjustDashboardZOrder();
        var drvRoot = (drivingInfoLoader && drivingInfoLoader.item) ? drivingInfoLoader.item : null;
        if (!drvRoot) return false;

        var sawInlineItems = false;
        try {
            // Order direct children of DrivingInfo so LeftInfo.qml is ALWAYS scanned first!
            var targets = [];
            var others = [];
            var dch = drvRoot.children;
            if (dch && dch.length) {
                for (var d = 0; d < dch.length; d++) {
                    var dc = dch[d];
                    if (!dc) continue;
                    var dsrc = "";
                    try { dsrc = dc.source ? String(dc.source) : ""; } catch (e) { dsrc = ""; }
                    if (dsrc.indexOf("LeftInfo.qml") >= 0) targets.push(dc);
                    else others.push(dc);
                }
            }
            for (var oi = 0; oi < others.length; oi++) targets.push(others[oi]);
            if (targets.length === 0) targets.push(drvRoot);

            // 1) Stock #1 ui1 text-based RunTimeInfoItem (0x79a840) — add pure-Rectangle inline bars
            if (!inlineBarComp) {
                inlineBarComp = Qt.createComponent("file:///etc/logging/RunTimeInlineBar.qml");
            }
            if (inlineBarComp && inlineBarComp.status === Component.Ready) {
                var rtItems = [];
                for (var ti = 0; ti < targets.length; ti++) {
                    walkAll(targets[ti], function(o) {
                        return o && o.mItemIcon !== undefined && o.mItemData !== undefined && o.mItemColor !== undefined && o.mIndex !== undefined;
                    }, rtItems, 0, { n: 800 });
                }

                if (rtItems.length > 0) sawInlineItems = true;
                for (var i = 0; i < rtItems.length; i++) {
                    var item = rtItems[i];
                    if (!item || hasInlineBarOverlay(item)) continue;
                    var idx = Number(item.mIndex);
                    if (idx !== 0 && idx !== 1 && idx !== 2 && idx !== 4) continue;
                    var barObj = inlineBarComp.createObject(item, {
                        "itemIndex": idx,
                        "x": 80,
                        "y": 18,
                        "z": 50
                    });
                    if (barObj) {
                        console.log("[LoggingBootstrap] attached RunTimeInlineBar idx=" + idx);
                    }
                }
            } else if (inlineBarComp && inlineBarComp.status === Component.Error) {
                console.log("[LoggingBootstrap] RunTimeInlineBar error:", inlineBarComp.errorString());
            }

            // 2) Stock m3/common/RunTimeInfo.qml gauges — add numeric readout + colored bars
            if (!numericReadoutComp) {
                numericReadoutComp = Qt.createComponent("file:///etc/logging/GaugeNumericReadout.qml");
            }
            if (numericReadoutComp && numericReadoutComp.status === Component.Ready) {
                var rtLoaders = [];
                for (var ti2 = 0; ti2 < targets.length; ti2++) {
                    walkAll(targets[ti2], function(o) {
                        if (!o || o.source === undefined || !o.item) return false;
                        return String(o.source).indexOf("m3/common/RunTimeInfo.qml") >= 0;
                    }, rtLoaders, 0, { n: 800 });
                }

                for (var li = 0; li < rtLoaders.length; li++) {
                    var rtRoot = rtLoaders[li].item;
                    if (!rtRoot) continue;
                    var grids = [];
                    walkAll(rtRoot, function(o) {
                        return o && o.columns === 1 && o.children && o.children.length >= 4;
                    }, grids, 0, { n: 150 });

                    for (var gi = 0; gi < grids.length; gi++) {
                        var grid = grids[gi];
                        for (var ci = 0; ci < grid.children.length && ci < 4; ci++) {
                            var gauge = grid.children[ci];
                            if (!gauge || gauge.mLevel === undefined) continue;
                            var kind = detectGaugeKind(gauge, ci);
                            if (kind.length === 0) continue;
                            if (!hasNumericOverlay(gauge)) {
                                numericReadoutComp.createObject(gauge, {
                                    "gaugeKind": kind,
                                    "x": 396,
                                    "y": 0,
                                    "z": 50
                                });
                            }
                            attachThermalColorBar(gauge, kind);
                        }
                    }
                }
            }
        } catch (e) {
            console.log("[LoggingBootstrap] enhanceRunTimeGauges err:", e);
        }
        return sawInlineItems;
    }

    // O(16) direct-child z-order & visibility pass — ZERO recursive scene walks!
    function adjustDashboardZOrder() {
        if (!dashboardRoot || !dashboardRoot.children) return;
        var hideStock = (loggingOverlay !== null && loggingOverlay.visible === true);
        if (loggingOverlay) {
            loggingOverlay.z = 100;
        }
        if (maintOverlay) {
            maintOverlay.z = 515;
        }
        var ch = dashboardRoot.children;
        for (var i = 0; i < ch.length; i++) {
            var child = ch[i];
            if (!child || child === loggingOverlay || child === maintOverlay) continue;
            var src = "";
            try { src = child.source ? String(child.source) : ""; } catch (e) { src = ""; }
            if (src.length === 0) continue;

            if (src.indexOf("MenuPage.qml") >= 0) {
                menuBarLoader = child;
                child.z = 500;
            } else if (src.indexOf("SplashInfo.qml") >= 0) {
                // In JLY BMW firmware, SplashInfo.qml is the permanent post-splash HUD overlay
                // (FuelMeter, CoolantMeter, Clock, Dte, Gear, DriveMode, OutsideTemp, Door, RadarInfo).
                // Hide while LOGGING is visible; automatically restored on stock styles, camera, map, or PDC radar.
                child.z = hideStock ? -10 : 0;
                try { child.opacity = hideStock ? 0 : 1; } catch (e) {}
                try { if (child.item) child.item.visible = !hideStock; } catch (e) {}
            } else if (src.indexOf("MaintentDialog.qml") >= 0) {
                child.z = 520;
            } else if (src.indexOf("ShellInfoNotify.qml") >= 0) {
                child.z = 530;
            } else if (src.indexOf("UpdateMcu.qml") >= 0) {
                child.z = 540;
            } else if (src.indexOf("UartDebug.qml") >= 0) {
                child.z = 545;
            } else if (src.indexOf("Explorer.qml") >= 0) {
                child.z = 546;
            } else if (src.indexOf("alarm_mask.png") >= 0) {
                child.z = 548;
            } else if (src.indexOf("Notify") >= 0) {
                var anyDoor = g && (Number(g.doorInfo) !== 0 || Number(g.doorLeftFront) !== 0 || Number(g.doorRightFront) !== 0 || Number(g.doorLeftRear) !== 0 || Number(g.doorRightRear) !== 0 || Number(g.doorTrunk) !== 0 || Number(g.doorHood) !== 0);
                var hideDoorNotify = hideStock && anyDoor;
                child.z = hideDoorNotify ? -10 : 510;
                try { child.opacity = hideDoorNotify ? 0 : 1; } catch (e) {}
                try { if (child.item) child.item.visible = !hideDoorNotify; } catch (e) {}
            } else if (src.indexOf("DrivingInfo.qml") >= 0) {
                drivingInfoLoader = child;
                child.z = hideStock ? -10 : 0;
                try { child.opacity = hideStock ? 0 : 1; } catch (e) {}
                try { if (child.item) child.item.visible = !hideStock; } catch (e) {}
            } else if (src.indexOf("VideoView.qml") >= 0 || src.indexOf("navi/Dashboard.qml") >= 0) {
                child.z = 0;
            } else if (src.indexOf("/bmw/") >= 0) {
                // Active stock theme loader (UI1Dashboard.qml, UI2Dashboard.qml, m3/Dashboard.qml, etc.)
                if (src.indexOf("Dashboard.qml") >= 0) {
                    stockDashLoader = child;
                }
                child.z = hideStock ? -10 : 0;
                try { child.opacity = hideStock ? 0 : 1; } catch (e) {}
            } else if (src.indexOf("ShiftIndicator.qml") >= 0 || src.indexOf("AccInfo.qml") >= 0 || src.indexOf("/common/M.qml") >= 0) {
                child.z = hideStock ? -10 : 0;
                try { child.opacity = hideStock ? 0 : 1; } catch (e) {}
            }
        }
    }

    function attachLoggingOverlay() {
        if (!dashboardRoot || loggingOverlay) return;
        try {
            var comp = Qt.createComponent("file:///etc/logging/TelemetryDashboard.qml");
            if (comp.status === Component.Ready) {
                var obj = comp.createObject(dashboardRoot, {
                    "x": 0,
                    "y": 0,
                    "width": 1920,
                    "height": 720,
                    "z": 100
                });
                if (obj) {
                    obj.styleId = Qt.binding(function() { return bootstrap.selectedStyle; });
                    obj.loggingActive = Qt.binding(function() {
                        return bootstrap.loggingEnabled === 1;
                    });
                    obj.diagShellBackend = Qt.binding(function() {
                        return bootstrap.shellBackendKind;
                    });
                    obj.shiftBeepRequested.connect(function() {
                        runBeepScript("play", "shift");
                    });
                    obj.diagShellStarts = Qt.binding(function() {
                        return bootstrap.shellStartCount;
                    });
                    obj.maintEval = Qt.binding(function() {
                        return bootstrap.maintEval;
                    });
                    obj.visible = Qt.binding(function() {
                        if (!g) return false;
                        // Step aside during boot/shutdown animations (played by the Launcher
                        // under the QML layer): splashEnd===0 while the boot video runs,
                        // acc===0 from key-off (shutdown video) until power-off, like stock styles.
                        return bootstrap.loggingEnabled === 1
                               && Number(g.splashEnd) !== 0
                               && Number(g.acc) !== 0
                               && Number(g.camera) === 0
                               && Number(g.map) === 0
                               && Number(g.radarEnabled) === 0;
                    });
                    loggingOverlay = obj;
                    adjustDashboardZOrder();
                }
            } else {
                console.log("[LoggingBootstrap] LoggingTheme error:", comp.errorString());
            }
        } catch (e) {
            console.log("[LoggingBootstrap] createObject err:", e);
        }
    }

    function attachMaintenanceOverlay() {
        if (!dashboardRoot || maintOverlay) return;
        try {
            var comp = Qt.createComponent("file:///etc/logging/MaintenanceOverlay.qml");
            if (comp.status === Component.Ready) {
                var obj = comp.createObject(dashboardRoot, {
                    "x": 0,
                    "y": 0,
                    "width": 1920,
                    "height": 720,
                    "z": 515
                });
                if (obj) {
                    obj.loggingActive = Qt.binding(function() {
                        return bootstrap.loggingEnabled === 1;
                    });
                    obj.evalSnap = Qt.binding(function() {
                        return bootstrap.maintEval;
                    });
                    maintOverlay = obj;
                    adjustDashboardZOrder();
                }
            } else {
                console.log("[LoggingBootstrap] MaintenanceOverlay error:", comp.errorString());
            }
        } catch (e) {
            console.log("[LoggingBootstrap] create MaintenanceOverlay err:", e);
        }
    }

    function tryHookVehiclePage() {
        if (!menuBarLoader || !menuBarLoader.item) return false;
        var vp = walkFind(menuBarLoader.item, function(o) {
            return o && o.mMenuVehicleStyleItem !== undefined && o.mMenuVehicleInfoItems !== undefined;
        }, 0, { n: 250 });
        if (!vp) return false;

        try {
            var styleArr = vp.mMenuVehicleStyleItem;
            var infoArrCheck = vp.mMenuVehicleInfoItems;
            var styleHooked = styleArr && styleArr.length > 0 && String(styleArr[0]).indexOf("MenuVehicleStyleCustom.qml") >= 0;
            var maintHooked = false;
            if (infoArrCheck && infoArrCheck.length) {
                for (var chk = 0; chk < infoArrCheck.length; chk++) {
                    if (String(infoArrCheck[chk]).indexOf("MenuMaintentCustom.qml") >= 0) {
                        maintHooked = true;
                        break;
                    }
                }
            }
            if (styleHooked && maintHooked) {
                vehiclePageHooked = true;
                return true;
            }

            var newStyleArr = [];
            if (styleArr && styleArr.length) {
                for (var s = 0; s < styleArr.length; s++) {
                    newStyleArr.push(s === 0 ? "file:///etc/logging/MenuVehicleStyleCustom.qml" : String(styleArr[s]));
                }
            } else {
                newStyleArr = ["file:///etc/logging/MenuVehicleStyleCustom.qml"];
            }
            vp.mMenuVehicleStyleItem = newStyleArr;

            var infoArr = vp.mMenuVehicleInfoItems;
            if (infoArr && infoArr.length) {
                var newInfoArr = [];
                for (var i = 0; i < infoArr.length; i++) {
                    var u = String(infoArr[i]);
                    if (u.indexOf("MenuVehicleStyle.qml") >= 0 && u.indexOf("/falcon/") < 0 && u.indexOf("/maserati/") < 0 && u.indexOf("/alphard/") < 0) {
                        newInfoArr.push("file:///etc/logging/MenuVehicleStyleCustom.qml");
                    } else if (u.indexOf("MenuVehicleStyleId7.qml") >= 0) {
                        newInfoArr.push("file:///etc/logging/MenuVehicleStyleId7Custom.qml");
                    } else if (u.indexOf("MenuVehicleStyleId8.qml") >= 0) {
                        newInfoArr.push("file:///etc/logging/MenuVehicleStyleId8Custom.qml");
                    } else if (u.indexOf("MaintentPage.qml") >= 0) {
                        newInfoArr.push("file:///etc/logging/MenuMaintentCustom.qml");
                    } else {
                        newInfoArr.push(u);
                    }
                }
                vp.mMenuVehicleInfoItems = newInfoArr;
            }
            vehiclePageHooked = true;
            return true;
        } catch (e) {
            console.log("[LoggingBootstrap] hook VehiclePage err:", e);
            return false;
        }
    }

    function discoverDashboard() {
        discoveryTries++;
        var top = findTopRoot();
        if (!top) return;

        var dash = walkFind(top, function(o) {
            return o && o.mDashboard !== undefined && o.mCompleted !== undefined;
        }, 0, { n: 300 });

        if (dash) {
            dashboardRoot = dash;
            attachMaintenanceOverlay();
            adjustDashboardZOrder();
            // Lazy-instantiate LoggingTheme ONLY when actually enabled (saves 300+ items on stock themes!)
            if (loggingEnabled === 1) {
                attachLoggingOverlay();
            }
            tryHookVehiclePage();
            if (loggingEnabled === 0) {
                if (!enhanceRunTimeGauges()) {
                    gaugeScanCount = 0;
                    gaugeEnhanceTimer.restart();
                }
            }
            discoveryTimer.stop();
        } else if (discoveryTries > 40) {
            discoveryTimer.stop();
        }
    }

    Timer {
        id: discoveryTimer
        interval: 300
        repeat: true
        running: true
        onTriggered: discoverDashboard()
    }

    // Short burst (max 6 ticks = 2.1s) ONLY after boot / BC press / menu close / style switch, stops immediately once attached!
    Timer {
        id: gaugeEnhanceTimer
        interval: 350
        repeat: true
        running: false
        onTriggered: {
            var done = enhanceRunTimeGauges();
            gaugeScanCount++;
            if (done || gaugeScanCount >= 6) {
                gaugeScanCount = 0;
                stop();
            }
        }
    }

    // Runs ONLY while native menu is open AND VehiclePage not yet hooked — stops immediately once hooked!
    Timer {
        id: menuHookTimer
        interval: 250
        repeat: true
        running: g !== null && Number(g.menuBarIndex) !== 0 && !vehiclePageHooked
        onTriggered: {
            if (!dashboardRoot) {
                discoverDashboard();
            } else {
                tryHookVehiclePage();
            }
        }
    }

    // Right thumbwheel, and voice button if enabled (issue #20). They reach the menu through bmw_obd_daemon,
    // so they work ONLY while one of our styles is active and the daemon runs with --wheel
    // (file /etc/logging/wheel.on). Keys go straight to the menu item's own key() function:
    // g.swcKey/g.swcState are never written, a write could break their binding to the stalk.
    property bool wheelOn: false
    property int wheelSeq: -1
    property int wheelFails: 0
    property bool wheelInFlight: false
    property double wheelSentMs: 0
    property int wheelGeneration: 0
    property int lastMenuBarIndex: 1

    // Not over the boot/shutdown animations or the rear camera
    function wheelAllowed() {
        return g !== null && Number(g.splashEnd) !== 0 && Number(g.acc) !== 0 && Number(g.camera) === 0;
    }

    readonly property var wheelMenu: ({
        isOpen: function() { return g !== null && Number(g.menuBarIndex) !== 0; },
        isPageOpen: function() { return g !== null && Number(g.menuPageIndex) !== 0; },
        open: function() {
            if (!wheelAllowed()) return;
            g.menuPageIndex = 0;
            g.menuBarItemIndex = 0;
            g.menuBarIndex = lastMenuBarIndex;
        },
        close: function() {
            if (!g) return;
            g.menuPageIndex = 0;
            g.menuBarItemIndex = 0;
            g.menuBarIndex = 0;
        },
        key: function(name) { sendMenuKey(name); },
        // Same as the double click on BC: only on Logging, the one style that shows the peaks
        hold: function() {
            if (selectedStyle === 99 && loggingOverlay && loggingOverlay.visible) loggingOverlay.resetPeaksAndHold();
        }
    })

    // Stock Dashboard.qml runs an 8 s auto-close Timer bound to
    // `g.menuBarIndex != 0 && !g.menuPageTimerStop` and only restarts it on SwcEvent.
    // Toggling menuPageTimerStop 1 -> 0 resets that Timer synchronously without touching
    // g.swcKey/g.swcState, and leaves it untouched if a page (factory/OTA) already stopped it.
    function restartMenuCloseTimer() {
        if (!g || g.menuPageTimerStop === undefined || Number(g.menuPageTimerStop) !== 0) return;
        g.menuPageTimerStop = 1;
        g.menuPageTimerStop = 0;
    }

    function sendMenuKey(name) {
        var root = (menuBarLoader && menuBarLoader.item) ? menuBarLoader.item : null;
        if (!g || !root) {
            console.log("[LoggingBootstrap] wheel: menu not found for key " + name);
            return;
        }
        var code = name === "up" ? g.swcUp : name === "down" ? g.swcDown : name === "enter" ? g.swcEnter : g.swcBack;
        var target = null;
        if (Number(g.menuPageIndex) !== 0) {
            target = walkFind(root, function(o) {
                return o.visible && typeof o.key === "function" && (o.styleMode !== undefined || o.viewMode !== undefined);
            }, 0, { n: 250 });
        }
        if (!target) {
            target = walkFind(root, function(o) { return o.visible && typeof o.key === "function"; }, 0, { n: 250 });
        }
        if (!target) {
            console.log("[LoggingBootstrap] wheel: no menu item takes key " + name);
            return;
        }
        try {
            target.key(code, 1);
            target.key(code, 0);
        } catch (e) {
            console.log("[LoggingBootstrap] wheel key err:", e);
        }
        if (Number(g.menuBarIndex) !== 0) restartMenuCloseTimer();
    }

    function pollWheel() {
        var now = Date.now();
        if (wheelInFlight && now >= wheelSentMs && now - wheelSentMs < 1500) return;
        wheelInFlight = true;
        wheelSentMs = now;
        var generation = ++wheelGeneration;
        var xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== 4 || generation !== wheelGeneration) return;
            wheelInFlight = false;
            var r = xhr.status === 200 ? WheelInput.parse(xhr.responseText) : null;
            if (!r) {
                // One lost reply keeps the number, so its events arrive with the next one
                if (++wheelFails >= 5) {
                    wheelOn = false;
                    wheelSeq = -1;
                }
                return;
            }
            wheelFails = 0;
            wheelOn = r.on;
            // First reply, or daemon restarted: take its number, never replay old clicks
            var known = wheelSeq >= 0 && r.seq >= wheelSeq;
            wheelSeq = r.seq;
            if (known) WheelInput.dispatch(r.ev, wheelMenu);
        };
        xhr.open("GET", "http://127.0.0.1:8765/wheel?after=" + wheelSeq + (wheelMenu.isOpen() ? "&menu=1" : ""), true);
        xhr.send();
    }

    Timer {
        id: wheelTimer
        interval: !wheelOn ? 5000 : (g !== null && Number(g.menuBarIndex) !== 0) ? 50 : 150
        repeat: true
        running: bootstrap.loggingEnabled === 1
        onRunningChanged: {
            wheelGeneration++;
            wheelInFlight = false;
            wheelFails = 0;
            wheelSeq = -1;
            wheelOn = false;
        }
        onTriggered: pollWheel()
    }

    // Lightweight 1 Hz guard ONLY while LOGGING is active (O(16) direct children, zero tree walk)
    Timer {
        id: layerGuardTimer
        interval: 1000
        repeat: true
        running: bootstrap.loggingEnabled === 1 && dashboardRoot !== null
        onTriggered: adjustDashboardZOrder()
    }

    Connections {
        target: loggingOverlay
        onVisibleChanged: adjustDashboardZOrder()
    }

    Connections {
        target: g
        onMenuBarIndexChanged: {
            if (g && Number(g.menuBarIndex) !== 0) {
                lastMenuBarIndex = Number(g.menuBarIndex);
                vehiclePageHooked = false;
                tryHookVehiclePage();
            } else if (loggingEnabled === 0) {
                gaugeScanCount = 0;
                gaugeEnhanceTimer.restart();
            }
            if (loggingEnabled === 1) adjustDashboardZOrder();
        }
        onMenuBarItemIndexSelectedChanged: if (!vehiclePageHooked) tryHookVehiclePage()
        onMenuBarItemIndexChanged: if (!vehiclePageHooked) tryHookVehiclePage()
        onMenuPageIndexChanged: {
            vehiclePageHooked = false;
            tryHookVehiclePage();
        }
        onDoorInfoChanged: if (loggingEnabled === 1) adjustDashboardZOrder()
        onNotifyShowChanged: if (loggingEnabled === 1) adjustDashboardZOrder()
        onCameraChanged: if (loggingEnabled === 1) adjustDashboardZOrder()
        onMapChanged: if (loggingEnabled === 1) adjustDashboardZOrder()
        onRadarEnabledChanged: if (loggingEnabled === 1) adjustDashboardZOrder()
        onDashboardChanged: {
            adjustDashboardZOrder();
            if (loggingEnabled === 0) {
                gaugeScanCount = 0;
                gaugeEnhanceTimer.restart();
            }
        }
        onRightInfoIndexChanged: {
            if (loggingEnabled === 0) {
                gaugeScanCount = 0;
                gaugeEnhanceTimer.restart();
            }
        }
        onLeftInfoIndexChanged: {
            if (loggingEnabled === 0) {
                gaugeScanCount = 0;
                gaugeEnhanceTimer.restart();
            }
        }
        onInfoFocusIndexChanged: {
            if (loggingEnabled === 0) {
                gaugeScanCount = 0;
                gaugeEnhanceTimer.restart();
            }
        }
        onSwcChangedChanged: {
            if (loggingEnabled === 0 && g && Number(g.swcState) === 0) {
                gaugeScanCount = 0;
                gaugeEnhanceTimer.restart();
            }
        }
        onSplashEndChanged: {
            if (g) {
                var sm = Number(g.driverMode);
                if (!isNaN(sm)) prevDriverMode = sm;
                resetDscGesture();
            }
            adjustDashboardZOrder();
            sendDmeFix("splashEnd");
            inquireStockMaint();
            refreshMaintenance(true);
            if (maintOverlay) maintOverlay.onIgnitionStateChanged();
            if (loggingEnabled === 0) {
                gaugeScanCount = 0;
                gaugeEnhanceTimer.restart();
            }
        }
        onAccChanged: {
            refreshMaintenance(true);
            if (maintOverlay) maintOverlay.onIgnitionStateChanged();
        }
        onMainTentChangedChanged: refreshMaintenance(true)
        onOdoChanged: refreshMaintenance(false)
        onRtcDateChanged: refreshMaintenance(false)
        onDriverModeChanged: handleDriverModeChange()
        onTachoSpeedChanged: {
            if (!g) return;
            var rpm = Number(g.tachoSpeed) || 0;
            if (!prevEngineRunning && rpm >= 400) {
                prevEngineRunning = true;
                sendDmeFix("engineStart");
                dmeStartFollowupTimer.restart();
            } else if (prevEngineRunning && rpm < 150) {
                prevEngineRunning = false;
            }
        }
    }

    Timer {
        id: dmeBootFixTimer
        interval: 2500
        repeat: true
        running: true
        onTriggered: {
            dmeFixTicks++;
            sendDmeFix("boot#" + dmeFixTicks);
            if (dmeFixTicks >= 3) stop();
        }
    }

    // Boot & recovery watchdog for bmw_obd_daemon (runs ONLY while LOGGING is active):
    // 1) At boot, Translation/SerialNumber loads BEFORE VehicleEvent (g.videoOutput), so
    //    this timer retries every 2.5s until VehicleEvent is ready and launches obd_ctl.sh start.
    // 2) If LoggingTheme reports !obdDaemonReachable after >= 10s, cleanly re-triggers start.
    Timer {
        id: obdWatchdogTimer
        interval: 2500
        repeat: true
        running: bootstrap.loggingEnabled === 1
        onTriggered: {
            if (!obdStartedOnce) {
                controlObdDaemon(true);
                return;
            }
            if (loggingOverlay && !loggingOverlay.obdDaemonReachable) {
                var now = Date.now();
                if (now - lastObdStartMs >= 10000) {
                    controlObdDaemon(true);
                }
            }
        }
    }

    Timer {
        id: dmeStartFollowupTimer
        interval: 3500
        repeat: false
        running: false
        onTriggered: sendDmeFix("engineStart+3.5s")
    }

    Timer {
        id: stockMaintInquireTimer
        interval: 3000
        repeat: false
        running: false
        onTriggered: {
            inquireStockMaint();
            refreshMaintenance(true);
        }
    }

    Component.onCompleted: {
        LoggingState.setController(bootstrap);
        MaintState.setController(bootstrap);
        MaintState.init(Funcs);
        MaintState.addListener(function() {
            refreshMaintenance(true);
        });
        refreshMaintenance(true);
        if (!MaintState.isOilSyncedFromMcu()) {
            stockMaintInquireTimer.restart();
        }
        if (g) {
            var cm = Number(g.driverMode);
            if (!isNaN(cm)) prevDriverMode = cm;
        }
        try {
            var saved = Number(Funcs.restore_properity("loggingThemeEnabled", 0));
            loggingEnabled = (saved === 1) ? 1 : 0;
        } catch (e) {
            loggingEnabled = 0;
        }
        try {
            var id = Number(Funcs.restore_properity("clusterStyleId", 99));
            selectedStyle = LoggingState.restoredStyle(id);
        } catch (e) {
            selectedStyle = 99;
        }
        LoggingState.enabled = (loggingEnabled === 1);
        sendDmeFix("init");
        if (loggingEnabled === 1) {
            controlObdDaemon(true);
        }
    }
}
