// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)

import QtQuick 2.12
import "LoggingState.js" as LoggingState

Item {
    id: root
    width: 1920
    height: 720
    clip: true

    // Exact fonts present in /usr/share/fonts/ on JLY Allwinner T507 cluster
    FontLoader { id: eurostileLoader; source: "file:///usr/share/fonts/EurostileLTW01-BoldEx2.ttf" }
    FontLoader { id: pirulenLoader;   source: "file:///usr/share/fonts/pirulen.ttf" }
    FontLoader { id: robotoLoader;    source: "file:///usr/share/fonts/Roboto-Regular.ttf" }

    readonly property string fLabel:  eurostileLoader.status === FontLoader.Ready ? eurostileLoader.name : "Eurostile"
    readonly property string fNumber: pirulenLoader.status === FontLoader.Ready   ? pirulenLoader.name   : "Pirulen"
    readonly property string fBody:   robotoLoader.status === FontLoader.Ready    ? robotoLoader.name    : "Roboto"

    readonly property var g: (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.item) ? mGlobalId.item : null

    // Reactive activation & bootstrap diagnostics bound by LoggingBootstrap.qml
    property bool loggingActive: false
    property string diagShellBackend: "none"
    property int diagShellStarts: 0
    property var maintEval: null
    readonly property bool maintHasAlert: maintEval !== null && maintEval.hasAlert === true
    readonly property bool maintIsRed: maintHasAlert && maintEval.isRed === true

    onLoggingActiveChanged: {
        if (!loggingActive) {
            obdReqInFlight = false;
            obdDaemonReachable = false;
            obdThorOk = false;
            obdDmeOk = false;
            obdEgsOk = false;
            obdAtfOk = false;
            obdDtcOk = false;
            obdDtcCnt = 0;
            obdDtcAct = 0;
            obdDtcCodes = "";
            obdBattSocOk = false;
            obdBattSocPct = 0;
            obdBattSohOk = false;
            obdBattSohPct = 0;
            obdDmeAgeMs = 999999;
            obdEgsAgeMs = 999999;
            obdHz = 0;
            obdStatus = "STOPPED";
            csvActive = false;
            watWarmLatched = false;
            shiftBeepArmed = true;
            obdOilPwmPct = 0;
            oilPressEngineOnTicks = 0;
            oilPressLowTicks = 0;
            oilPressAlarmActive = false;
        } else {
            obdReqInFlight = false;
            obdStatus = "INIT";
            refreshActiveAlarms();
        }
    }

    // Fixed telemetry configuration (BMW F10 535i N55 PWG MHD Stg2+ + ZF 8HP45 xHP Stg3)
    readonly property int rpmMax: 8000
    readonly property int numRpmSegs: 64
    readonly property real boostMaxBar: 1.80
    readonly property real oilPressMaxBar: 6.00

    // =========================================================================
    // LIVE THOR OBD DAEMON STATE (polled via http://127.0.0.1:8765/live.json @ 10 Hz)
    // =========================================================================
    property bool obdReqInFlight: false
    property double obdReqSentMs: 0
    property bool obdDaemonReachable: false
    property bool obdThorOk: false
    property bool obdDmeOk: false
    property bool obdEgsOk: false
    property int obdDmeAgeMs: 999999
    property int obdEgsAgeMs: 999999
    property real obdHz: 0
    property string obdStatus: "INIT"
    property string obdWifiState: ""
    property int obdLastXhrStatus: -1

    // Live DME values from THOR
    property real obdRpm: 0
    property real obdBoostBar: 0
    property real obdBoostTgtBar: 0
    property real obdBoostPkBar: 0
    property real obdThrottlePct: 0
    property real obdPedalPct: 0
    property real obdOilTempC: 0
    property real obdCoolantC: 0
    property real obdIatC: 0
    property real obdOilPressBar: 0
    property real obdOilPressTgtBar: 0
    property real obdOilPressMinBar: 0
    property real obdOilPwmPct: 0
    property real obdHpfpBar: 0
    property real obdAfr: 14.7
    property bool obdLamCut: false
    property real obdBattV: 0
    property bool obdBattSocOk: false
    property int obdBattSocPct: 0
    property bool obdBattSohOk: false
    property int obdBattSohPct: 0
    property bool obdCylOk: false
    property var obdCorr: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
    property var obdMisf: [0, 0, 0, 0, 0, 0]
    property int obdMisfTot: 0

    // Live EGS ZF 8HP45 values from THOR
    property bool obdAtfOk: false
    property real obdAtfC: 0
    property real obdAtfMaxC: 0

    // Live DME DTC fault memory (read-only UDS 0x19 0x02 0x0C)
    property bool obdDtcOk: false
    property int obdDtcCnt: 0
    property int obdDtcAct: 0
    property string obdDtcCodes: ""
    readonly property bool dtcLive: dmeLive && obdDtcOk
    readonly property bool dtcHasErrors: dtcLive && obdDtcCnt > 0
    readonly property bool dtcIsRed: dtcHasErrors && obdDtcAct > 0
    readonly property string dtcFirstCode: {
        if (!dtcHasErrors || obdDtcCodes.length === 0) return "";
        var sp = obdDtcCodes.indexOf(" ");
        return sp > 0 ? obdDtcCodes.substring(0, sp) : obdDtcCodes;
    }
    readonly property string dtcPillText: {
        if (!dtcLive) return "";
        if (obdDtcCnt === 0) return "DTC OK";
        return "DTC " + obdDtcCnt + ": " + dtcFirstCode + (obdDtcCnt > 1 ? (" +" + (obdDtcCnt - 1)) : "");
    }
    readonly property string dtcFooterText: {
        if (!dtcHasErrors) return "";
        var codesFmt = obdDtcCodes.split(" ").join(" \u2022 ");
        return (dtcIsRed ? "DME ERR (" : "DME DTC (") + obdDtcCnt + "): " + codesFmt;
    }

    // Live USB & CSV state from C daemon
    property bool usbMounted: false
    property real usbPct: 0
    property real usbFreeGb: 0
    property int usbRotatedCnt: 0
    property bool csvActive: false
    property bool csvFullStop: false
    property int csvRows: 0
    property int csvElapsedSec: 0
    property string csvName: ""

    readonly property bool dmeLive: obdDmeOk && obdDmeAgeMs < 3500
    readonly property bool egsLive: obdEgsOk && obdAtfOk && obdEgsAgeMs < 5000

    // =========================================================================
    // LIVE TELEMETRY SIGNALS (MCU 60 Hz + THOR OBD real data with clean fallback)
    // =========================================================================
    readonly property int liveRpm: {
        var mr = g ? (Number(g.tachoSpeed) || 0) : 0;
        if (mr > 0) return Math.max(0, Math.min(rpmMax, Math.round(mr)));
        if (dmeLive && obdRpm > 0) return Math.max(0, Math.min(rpmMax, Math.round(obdRpm)));
        return 0;
    }
    readonly property int liveSpeed: g ? Math.max(0, Number(g.vehicleSpeed) || 0) : 0
    readonly property string liveGear: (g && g.gearString && String(g.gearString).length > 0) ? String(g.gearString) : "P"

    // Oil Temp (prefers DME real if live, else MCU)
    readonly property int mcuOilTemp: g ? Number(g.oilTemp) : 0xFF
    readonly property bool mcuOilValid: mcuOilTemp !== 0xFF && mcuOilTemp !== 0xFE && mcuOilTemp !== 0xFC && mcuOilTemp >= -40 && mcuOilTemp <= 200
    readonly property bool oilTempValid: dmeLive || mcuOilValid
    readonly property real rawOilTemp: dmeLive ? obdOilTempC : (mcuOilValid ? mcuOilTemp : 0)
    readonly property real oilTempPct: oilTempValid ? clampPct((rawOilTemp - 20.0) / 120.0 * 100.0) : 0

    // Coolant H2O (prefers DME real if live, else MCU)
    readonly property int mcuWaterTemp: g ? Number(g.waterTemp) : 0xFF
    readonly property bool mcuWaterValid: mcuWaterTemp !== 0xFF && mcuWaterTemp !== 0xFE && mcuWaterTemp !== 0xFC && mcuWaterTemp >= -40 && mcuWaterTemp <= 160
    readonly property bool waterTempValid: dmeLive || mcuWaterValid
    readonly property real rawWaterTemp: dmeLive ? obdCoolantC : (mcuWaterValid ? mcuWaterTemp : 0)
    readonly property real waterTempPct: waterTempValid ? clampPct((rawWaterTemp - 20.0) / 100.0 * 100.0) : 0

    // 8HP ATF Oil Temp (real from THOR EGS 0xDA12; clean "--" when offline)
    readonly property bool atfTempValid: egsLive
    readonly property real rawAtfTemp: atfTempValid ? obdAtfC : 0
    readonly property real atfTempPct: atfTempValid ? clampPct((rawAtfTemp - 20.0) / 115.0 * 100.0) : 0

    // Battery Voltage (prefers DME IBS 0x5853 if live & valid, else MCU)
    readonly property real mcuBatt: g ? Number(g.batterVoltage) : 0xFF
    readonly property bool mcuBattValid: mcuBatt !== 0xFF && mcuBatt !== 0xFE && mcuBatt >= 6.0 && mcuBatt <= 19.9
    readonly property bool battValid: (dmeLive && obdBattV >= 6.0 && obdBattV <= 19.9) || mcuBattValid
    readonly property real rawBatt: (dmeLive && obdBattV >= 6.0 && obdBattV <= 19.9) ? obdBattV : (mcuBattValid ? mcuBatt : 0)
    readonly property bool battEngineRunning: liveRpm >= 400
    readonly property bool battIsRed: battValid && (battEngineRunning ? (rawBatt < 12.4 || rawBatt > 15.2) : (rawBatt < 11.6 || rawBatt > 15.2))
    readonly property bool battIsAmber: battValid && !battIsRed && (battEngineRunning ? (rawBatt < 13.2 || rawBatt > 15.0) : (rawBatt < 12.0))
    readonly property bool battSocValid: dmeLive && obdBattSocOk
    readonly property bool battSohValid: dmeLive && obdBattSohOk
    readonly property bool battSocRed: battSocValid && obdBattSocPct < 45
    readonly property bool battSocAmb: battSocValid && !battSocRed && obdBattSocPct < 65
    readonly property bool battSohRed: battSohValid && obdBattSohPct < 55
    readonly property bool battSohAmb: battSohValid && !battSohRed && obdBattSohPct < 75
    readonly property int battBarPct: battSocValid ? obdBattSocPct : (battSohValid ? obdBattSohPct : 0)
    readonly property string battBarCol: (battSocRed || battSohRed) ? "#FF4D57" : ((battSocAmb || battSohAmb) ? "#F59E0B" : "#4ADE80")

    // =========================================================================
    // WARM-UP TRINITY (Oil >= 90, H2O >= 80 hyst 76, 8HP >= 70) + DYNAMIC REDLINE & SHIFT!
    // =========================================================================
    property bool watWarmLatched: false
    readonly property bool oilWarm: !oilTempValid || rawOilTemp >= 90.0
    readonly property bool watWarm: !waterTempValid || rawWaterTemp >= 80.0 || (watWarmLatched && rawWaterTemp >= 76.0)
    readonly property bool atfWarm: !atfTempValid || rawAtfTemp >= 70.0
    readonly property bool warmupValid: oilTempValid || waterTempValid || atfTempValid
    readonly property bool trinityWarm: warmupValid && oilWarm && watWarm && atfWarm

    readonly property int warmupPct: {
        if (!warmupValid) return 0;
        if (trinityWarm) return 100;
        var pO = oilTempValid ? clampPct((rawOilTemp - 20.0) / 70.0 * 100.0) : 100;
        var pW = waterTempValid ? clampPct((rawWaterTemp - 20.0) / 60.0 * 100.0) : 100;
        var pA = atfTempValid ? clampPct((rawAtfTemp - 20.0) / 50.0 * 100.0) : 100;
        return Math.min(99, Math.round(Math.min(pO, Math.min(pW, pA))));
    }

    // Dynamic redline: follows Oil Temp (2500 cold -> 7000 warm) AND protects cold 8HP (<70 C -> 3000..5000 RPM)
    readonly property real oilWarmFrac: !oilTempValid ? 1.0 : Math.max(0.0, Math.min(1.0, (rawOilTemp - 40.0) / 50.0))
    readonly property int rpmRedOil: Math.round((2500 + oilWarmFrac * 4500) / 125.0) * 125
    readonly property real atfWarmFrac: !atfTempValid ? 1.0 : Math.max(0.0, Math.min(1.0, (rawAtfTemp - 25.0) / 45.0))
    readonly property int rpmRedAtf: atfWarm ? 7000 : (Math.round((3000 + atfWarmFrac * 2000) / 125.0) * 125)
    readonly property int rpmRedStart: Math.min(rpmRedOil, rpmRedAtf)
    readonly property bool cappedByAtf: atfTempValid && !atfWarm && oilWarm && (rpmRedAtf < rpmRedOil)

    // Optimal WOT Shift RPM per gear (N55 PWG MHD Stg2+ + ZF 8HP45 anti-overboost landing >= 4500 RPM)
    readonly property int optimalShiftBase: {
        var gs = liveGear;
        var num = 0;
        for (var i = 0; i < gs.length; i++) {
            var ch = gs.charAt(i);
            if (ch >= "1" && ch <= "8") { num = parseInt(ch, 10); break; }
        }
        if (num === 1) return 6500;
        if (num === 2) return 6400;
        return 6100;
    }
    readonly property int shiftRpm: Math.min(optimalShiftBase, rpmRedStart)
    readonly property int shiftWarnRpm: Math.max(1500, shiftRpm - 500)
    readonly property bool shiftFlashActive: liveRpm >= shiftRpm && liveRpm >= 1500
    readonly property bool shiftBeepTrigger: liveRpm >= optimalShiftBase && liveRpm >= 1500 && trinityWarm && !cappedByAtf

    // v4.8 SHIFT beep: one beep per pull at optimalShiftBase, only with engine warm
    // (no beep on cold-oil / cold-8HP caps), re-armed when RPM drops under optimalShiftBase - 500, min gap 1.5 s.
    signal shiftBeepRequested()
    property bool shiftBeepArmed: true
    property double shiftBeepLastMs: 0
    onShiftBeepTriggerChanged: {
        if (!shiftBeepTrigger || !shiftBeepArmed || !visible) return;
        var nowMs = Date.now();
        if (nowMs - shiftBeepLastMs < 1500 && nowMs >= shiftBeepLastMs) return;
        shiftBeepArmed = false;
        shiftBeepLastMs = nowMs;
        shiftBeepRequested();
    }
    onLiveRpmChanged: {
        if (!shiftBeepArmed && liveRpm < (optimalShiftBase - 500)) shiftBeepArmed = true;
    }

    // =========================================================================
    // THROTTLE CUT, OVERBOOST, OIL PRESSURE, 6-CYL KNOCK & MISFIRE ALARMS
    // =========================================================================
    readonly property bool throttleCut: dmeLive && obdPedalPct >= 85.0 && obdThrottlePct < 75.0

    readonly property real boostDev: dmeLive ? (obdBoostBar - obdBoostTgtBar) : 0.0
    readonly property bool boostOvershootRed: dmeLive && obdBoostBar > 0.40 && boostDev >= 0.30
    readonly property bool boostOvershootAmb: dmeLive && !boostOvershootRed && obdBoostBar > 0.40 && boostDev >= 0.20

    // Oil Pressure: Real DME gauge BAR when THOR live, else MCU % fallback
    property bool sawMcuOilPress: false
    readonly property int rawMcuOilPressPct: g ? Number(g.oilPressurePercentage) : 0
    readonly property bool mcuOilPressValid: sawMcuOilPress && rawMcuOilPressPct !== 0xFF && rawMcuOilPressPct >= 0 && rawMcuOilPressPct <= 100
    readonly property bool oilPressUseBar: dmeLive
    readonly property bool oilPressValid: oilPressUseBar || mcuOilPressValid

    readonly property real oilPressCritBar: {
        if (liveRpm <= 1000) return 1.00;
        if (liveRpm <= 3000) return 1.00 + ((liveRpm - 1000.0) / 2000.0) * 1.10;
        if (liveRpm <= 5000) return 2.10 + ((liveRpm - 3000.0) / 2000.0) * 0.90;
        return 3.00;
    }
    readonly property int oilPressCritPct: {
        if (liveRpm < 1500) return 18;
        if (liveRpm < 3000) return Math.round(18 + ((liveRpm - 1500) / 1500.0) * 12);
        if (liveRpm < 5000) return Math.round(30 + ((liveRpm - 3000) / 2000.0) * 10);
        return 40;
    }
    readonly property bool oilPressLowRaw: {
        if (!oilPressValid || liveRpm < 500) return false;
        if (oilPressUseBar) {
            var closedLoopTgtLow = (obdOilPwmPct >= 5.0 && obdOilTempC >= 45.0 && obdOilPressTgtBar > 2.4 && obdOilPressBar < (obdOilPressTgtBar - 1.3));
            return (obdOilPressBar < oilPressCritBar) || closedLoopTgtLow;
        }
        return rawMcuOilPressPct < oilPressCritPct;
    }
    readonly property bool oilPressWarnRaw: {
        if (!oilPressValid || liveRpm < 500 || oilPressAlarmActive || oilPressEngineOnTicks < 30) return false;
        if (oilPressUseBar) return obdOilPressBar < (oilPressCritBar + 0.25);
        return rawMcuOilPressPct < (oilPressCritPct + 8);
    }
    property int oilPressEngineOnTicks: 0
    property int oilPressLowTicks: 0
    property bool oilPressAlarmActive: false

    // 6-Cylinder Knock & Misfire aggregate severity
    readonly property real worstKnockVal: {
        var w = 0.0;
        for (var i = 0; i < 6; i++) {
            var v = Number(obdCorr[i]) || 0.0;
            if (v < w) w = v;
        }
        return w;
    }
    readonly property int worstKnockCyl: {
        var w = 0.0, c = 1;
        for (var i = 0; i < 6; i++) {
            var v = Number(obdCorr[i]) || 0.0;
            if (v < w) { w = v; c = i + 1; }
        }
        return c;
    }
    readonly property int maxMisfVal: {
        var m = 0;
        for (var i = 0; i < 6; i++) {
            var v = Number(obdMisf[i]) || 0;
            if (v > m) m = v;
        }
        return m;
    }
    readonly property int maxMisfCyl: {
        var m = 0, c = 1;
        for (var i = 0; i < 6; i++) {
            var v = Number(obdMisf[i]) || 0;
            if (v > m) { m = v; c = i + 1; }
        }
        return c;
    }
    readonly property bool knockRed: dmeLive && worstKnockVal <= -4.6
    readonly property bool knockAmb: dmeLive && !knockRed && worstKnockVal <= -2.6
    readonly property bool misfLoadActive: obdPedalPct >= 25.0 || obdBoostBar >= 0.15
    readonly property bool misfRed: dmeLive && maxMisfVal >= 3
    readonly property bool misfAmb: dmeLive && !misfRed && maxMisfVal >= 1 && misfLoadActive
    readonly property bool cylRed: knockRed || misfRed
    readonly property bool cylAmb: !cylRed && (knockAmb || misfAmb)

    readonly property bool oilOverRed: oilTempValid && rawOilTemp >= 130.0
    readonly property bool watOverRed: waterTempValid && rawWaterTemp >= 113.0
    readonly property bool atfOverRed: atfTempValid && rawAtfTemp >= 120.0

    readonly property string heroAlertText: {
        if (oilPressAlarmActive) return "PRESSIONE OLIO BASSA";
        if (atfOverRed) return "8HP SOVRATEMP " + Math.round(rawAtfTemp) + "\u00B0C";
        if (oilOverRed || watOverRed) return "SOVRATEMPERATURA MOTORE";
        if (misfRed) return "MISFIRE CYL " + maxMisfCyl + " (" + maxMisfVal + "\u00D7)";
        if (knockRed) return "KNOCK CYL " + worstKnockCyl + " (" + worstKnockVal.toFixed(1) + "\u00B0)";
        if (dtcIsRed) return "DME ERR: " + dtcFirstCode + (obdDtcCnt > 1 ? (" +" + (obdDtcCnt - 1)) : "");
        return "";
    }
    readonly property bool heroAlertActive: heroAlertText.length > 0

    // Fuel Tank, Outside Temp, ODO, Drive Mode
    readonly property int rawFuelPct: g ? Number(g.fuelPercentage) : 0
    readonly property bool fuelValid: rawFuelPct >= 0 && rawFuelPct <= 100
    readonly property int totalFuelLiters: g ? (Math.max(0, Number(g.mainTank) || 0) + Math.max(0, Number(g.subTank) || 0)) : 0
    readonly property int rawDte: g ? Number(g.dte) : 0xFFFF
    readonly property bool dteValid: rawDte !== 0xFFFF && rawDte !== 0xFFFE && rawDte >= 0 && rawDte < 5000
    readonly property real rawOutTemp: g ? Number(g.outSideTemp) : 0xFE
    readonly property bool outTempValid: rawOutTemp !== 0xFE && rawOutTemp !== 0xFF && rawOutTemp !== 0xFC && rawOutTemp > -60 && rawOutTemp < 90
    readonly property real rawOdo: g ? Number(g.odo) : 0xFFFFFF
    readonly property bool odoValid: rawOdo !== 0xFFFFFF && rawOdo >= 0 && rawOdo < 9999999

    readonly property string driveModeStr: {
        if (!g) return "";
        try {
            var s = g.getDriveModeItem();
            return s ? String(s) : "";
        } catch (e) {
            return "";
        }
    }
    readonly property bool isSportMode: driveModeStr.indexOf("SPORT") >= 0 || driveModeStr.indexOf("DSC") >= 0 || driveModeStr.indexOf("TRACTION") >= 0
    readonly property bool isEcoMode: driveModeStr.indexOf("ECO") >= 0

    // Peak hold & session tracking
    property int peakRpm: 0
    property real maxOilTemp: -999
    property real maxWaterTemp: -999
    property real maxAtfTemp: -999
    property int minMcuOilPress: 999

    // Warm-up ETA
    property var warmupHist: []
    property string warmupEtaText: "-- MIN"

    // Flash / UI state
    property bool shiftFlashOn: true
    property bool recDotOn: true
    property double lastBcClickMs: 0
    property bool bcPressWasHold: false
    property bool showResetToast: false
    property var activeAlarms: []

    readonly property string openDoorsText: {
        if (!g || Number(g.doorInfo) === 0) return "";
        var parts = [];
        try {
            if (g.getDoorState(0)) parts.push("ANT SX");
            if (g.getDoorState(1)) parts.push("ANT DX");
            if (g.getDoorState(2)) parts.push("POST SX");
            if (g.getDoorState(3)) parts.push("POST DX");
            if (g.getDoorState(4)) parts.push("COFANO");
            if (g.getDoorState(5)) parts.push("BAGAGLIAIO");
        } catch (e) {}
        return parts.length > 0 ? ("PORTA APERTA: " + parts.join(" \u2022 ")) : "PORTA APERTA";
    }

    // =========================================================================
    // HELPERS
    // =========================================================================
    function clampPct(v) {
        if (isNaN(v) || !isFinite(v)) return 0;
        return Math.max(0, Math.min(100, v));
    }

    function pad2(n) {
        var v = Math.floor(Number(n) || 0);
        return v < 10 ? ("0" + v) : String(v);
    }

    function formatThousands(val) {
        var s = String(Math.round(val));
        var out = "";
        var cnt = 0;
        for (var i = s.length - 1; i >= 0; i--) {
            if (cnt > 0 && cnt % 3 === 0) out = "." + out;
            out = s.charAt(i) + out;
            cnt++;
        }
        return out;
    }

    function formatDuration(sec) {
        var m = Math.floor(sec / 60);
        var s = sec % 60;
        return pad2(m) + ":" + pad2(s);
    }

    function formatRowCount(n) {
        if (n >= 1000) return (n / 1000.0).toFixed(1) + "K ROW";
        return n + " ROW";
    }

    function buildRtcToken() {
        var rawD = (g && g.rtcDate) ? String(g.rtcDate).replace(/^\s+|\s+$/g, "") : "";
        var dStr = "";
        var dYear = 0;
        var dParts = rawD.split(/[-/]/);
        if (dParts.length === 3 && /^\d+$/.test(dParts[0]) && /^\d+$/.test(dParts[1]) && /^\d+$/.test(dParts[2])) {
            var py = parseInt(dParts[0], 10);
            var pm = parseInt(dParts[1], 10);
            var pd = parseInt(dParts[2], 10);
            if (py >= 2024 && py <= 2099 && pm >= 1 && pm <= 12 && pd >= 1 && pd <= 31) {
                dYear = py;
                dStr = String(py) + pad2(pm) + pad2(pd);
            }
        } else {
            var strippedD = rawD.replace(/[^0-9]/g, "");
            if (strippedD.length >= 8) {
                var sy2 = parseInt(strippedD.substring(0, 4), 10);
                if (!isNaN(sy2) && sy2 >= 2024 && sy2 <= 2099) {
                    dYear = sy2;
                    dStr = strippedD.substring(0, 8);
                }
            }
        }
        var rawT = (g && g.rtcTime) ? String(g.rtcTime) : "";
        var tParts = rawT.replace(/[^0-9:]/g, "").split(":");
        var tStr = "";
        if (tParts.length >= 2 && tParts[0].length > 0 && tParts[1].length > 0) {
            tStr = pad2(parseInt(tParts[0], 10)) + pad2(parseInt(tParts[1], 10));
            if (tParts.length >= 3 && tParts[2].length > 0) {
                tStr += pad2(parseInt(tParts[2], 10));
            }
        } else {
            tStr = rawT.replace(/[^0-9]/g, "");
        }
        var d = new Date();
        var sysYear = d.getFullYear();
        if (dYear < 2024) {
            if (sysYear >= 2024) {
                dStr = String(sysYear) + pad2(d.getMonth() + 1) + pad2(d.getDate());
            } else {
                dStr = "19700101";
            }
        }
        if (tStr.length < 4) {
            if (sysYear < 2024) {
                return "";
            }
            tStr = pad2(d.getHours()) + pad2(d.getMinutes()) + pad2(d.getSeconds());
        } else if (tStr.length === 4) {
            tStr = tStr + pad2(d.getSeconds());
        } else {
            tStr = tStr.substring(0, 6);
        }
        return dStr + "_" + tStr;
    }

    function resetPeaksAndHold() {
        peakRpm = liveRpm;
        maxOilTemp = oilTempValid ? rawOilTemp : -999;
        maxWaterTemp = waterTempValid ? rawWaterTemp : -999;
        maxAtfTemp = atfTempValid ? rawAtfTemp : -999;
        minMcuOilPress = mcuOilPressValid ? rawMcuOilPressPct : 999;

        try {
            var xhr = new XMLHttpRequest();
            xhr.open("GET", "http://127.0.0.1:8765/reset", true);
            xhr.send();
        } catch (e) {}

        showResetToast = true;
        resetToastTimer.restart();
    }

    function pollObdDaemon() {
        var now = Date.now();
        if (obdReqInFlight) {
            if (now - obdReqSentMs < 1500) return;
            obdReqInFlight = false;
        }
        obdReqInFlight = true;
        obdReqSentMs = now;

        var rtcTok = buildRtcToken();
        var qs = "?spd=" + liveSpeed
            + "&gear=" + encodeURIComponent(liveGear)
            + "&mode=" + encodeURIComponent(driveModeStr || "NONE")
            + "&fuel=" + (fuelValid ? rawFuelPct : 0)
            + "&odo=" + (odoValid ? Math.round(rawOdo) : 0)
            + "&out=" + (outTempValid ? rawOutTemp.toFixed(1) : "0")
            + "&oil_p=" + (mcuOilPressValid ? rawMcuOilPressPct : 0)
            + (rtcTok.length > 0 ? ("&rtc=" + encodeURIComponent(rtcTok)) : "");

        try {
            var xhr = new XMLHttpRequest();
            xhr.open("GET", "http://127.0.0.1:8765/live.json" + qs, true);
            xhr.onreadystatechange = function() {
                if (xhr.readyState !== 4) return;
                obdReqInFlight = false;
                obdLastXhrStatus = Number(xhr.status) || 0;
                if (xhr.status === 200 && xhr.responseText && xhr.responseText.length > 2) {
                    try {
                        var j = JSON.parse(xhr.responseText);
                        obdDaemonReachable = true;
                        obdThorOk = Number(j.thor_ok) === 1;
                        obdDmeOk = Number(j.dme_ok) === 1;
                        obdEgsOk = Number(j.egs_ok) === 1;
                        obdDmeAgeMs = Number(j.dme_age_ms);
                        obdEgsAgeMs = Number(j.egs_age_ms);
                        obdHz = Number(j.hz) || 0;
                        obdStatus = String(j.status || "");
                        obdWifiState = String(j.wifi || "");

                        if (obdDmeOk) {
                            obdRpm = Number(j.rpm) || 0;
                            obdBoostBar = Number(j.boost) || 0;
                            obdBoostTgtBar = Number(j.boost_tgt) || 0;
                            obdBoostPkBar = Number(j.boost_pk) || 0;
                            obdThrottlePct = Number(j.thr) || 0;
                            obdPedalPct = Number(j.ped) || 0;
                            obdOilTempC = Number(j.oil_t) || 0;
                            obdCoolantC = Number(j.coolant) || 0;
                            obdIatC = Number(j.iat) || 0;
                            obdOilPressBar = Number(j.oil_p) || 0;
                            obdOilPressTgtBar = Number(j.oil_p_tgt) || 0;
                            obdOilPressMinBar = Number(j.oil_p_min) || 0;
                            obdOilPwmPct = Number(j.oil_pwm) || 0;
                            obdHpfpBar = Number(j.hpfp) || 0;
                            obdAfr = Number(j.afr) || 14.7;
                            obdLamCut = Number(j.lam_cut) === 1;
                            obdBattV = Number(j.batt) || 0;
                            obdBattSocOk = Number(j.batt_soc_ok) === 1;
                            obdBattSocPct = obdBattSocOk ? (Number(j.batt_soc) || 0) : 0;
                            obdBattSohOk = Number(j.batt_soh_ok) === 1;
                            obdBattSohPct = obdBattSohOk ? (Number(j.batt_soh) || 0) : 0;
                            obdCylOk = Number(j.cyl_ok) === 1;
                            if (j.corr && j.corr.length === 6) obdCorr = j.corr;
                            if (j.misf && j.misf.length === 6) obdMisf = j.misf;
                            obdMisfTot = Number(j.misf_tot) || 0;
                        }
                        obdAtfOk = Number(j.atf_ok) === 1;
                        if (obdAtfOk) {
                            obdAtfC = Number(j.atf_t) || 0;
                            obdAtfMaxC = Number(j.atf_max) || 0;
                        }
                        obdDtcOk = Number(j.dtc_ok) === 1;
                        if (obdDtcOk) {
                            obdDtcCnt = Number(j.dtc_cnt) || 0;
                            obdDtcAct = Number(j.dtc_act) || 0;
                            obdDtcCodes = String(j.dtc_codes || "");
                        } else {
                            obdDtcCnt = 0;
                            obdDtcAct = 0;
                            obdDtcCodes = "";
                        }
                        usbMounted = Number(j.usb_ok) === 1;
                        usbPct = Number(j.usb_pct) || 0;
                        usbFreeGb = Number(j.usb_free_gb) || 0;
                        usbRotatedCnt = Number(j.usb_rot) || 0;
                        csvActive = Number(j.csv_ok) === 1;
                        csvFullStop = Number(j.csv_full) === 1;
                        csvRows = Number(j.csv_rows) || 0;
                        csvElapsedSec = Number(j.csv_sec) || 0;
                        csvName = String(j.csv_name || "");
                    } catch (pe) {}
                } else {
                    obdDaemonReachable = false;
                    obdThorOk = false;
                    obdDmeOk = false;
                    obdEgsOk = false;
                    obdDtcOk = false;
                    obdBattSocOk = false;
                    obdBattSohOk = false;
                }
            };
            xhr.send();
        } catch (e) {
            obdReqInFlight = false;
        }
    }

    function updatePeaksAndAlarms() {
        if (!sawMcuOilPress && rawMcuOilPressPct > 0 && rawMcuOilPressPct <= 100 && rawMcuOilPressPct !== 0xFF) {
            sawMcuOilPress = true;
        }
        if (liveRpm > peakRpm) peakRpm = liveRpm;
        if (oilTempValid && rawOilTemp > maxOilTemp) maxOilTemp = rawOilTemp;
        if (waterTempValid && rawWaterTemp > maxWaterTemp) maxWaterTemp = rawWaterTemp;
        if (atfTempValid && rawAtfTemp > maxAtfTemp) maxAtfTemp = rawAtfTemp;
        if (mcuOilPressValid && liveRpm > 400 && rawMcuOilPressPct < minMcuOilPress) minMcuOilPress = rawMcuOilPressPct;

        if (!waterTempValid) {
            watWarmLatched = false;
        } else if (rawWaterTemp >= 80.0) {
            watWarmLatched = true;
        } else if (rawWaterTemp < 76.0) {
            watWarmLatched = false;
        }

        // Debounced RPM-dependent low oil pressure alarm (3.0s post-crank grace, 1.0s trigger, clean recovery)
        if (!oilPressValid || liveRpm < 450) {
            oilPressEngineOnTicks = 0;
            oilPressLowTicks = 0;
            oilPressAlarmActive = false;
        } else {
            if (oilPressEngineOnTicks < 30) {
                oilPressEngineOnTicks++;
                oilPressLowTicks = 0;
            } else if (oilPressLowRaw) {
                oilPressLowTicks++;
                if (oilPressLowTicks >= 10) oilPressAlarmActive = true;
            } else {
                oilPressLowTicks = 0;
                if (oilPressAlarmActive) {
                    var recOk = oilPressUseBar ? (obdOilPressBar >= oilPressCritBar + 0.20) : (rawMcuOilPressPct >= oilPressCritPct + 2);
                    if (recOk) oilPressAlarmActive = false;
                }
            }
        }
    }

    function updateWarmupEta(now) {
        if (!warmupValid || trinityWarm) {
            warmupEtaText = "PRONTO";
            return;
        }
        if (liveRpm < 400) {
            warmupEtaText = "-- MIN";
            return;
        }
        var remOil = oilTempValid ? Math.max(0, 90.0 - rawOilTemp) : 0;
        var remWat = waterTempValid ? Math.max(0, 80.0 - rawWaterTemp) : 0;
        var remAtf = atfTempValid ? Math.max(0, 70.0 - rawAtfTemp) : 0;
        if (remOil <= 0 && remWat <= 0 && remAtf <= 0) {
            warmupEtaText = "<1 MIN";
            return;
        }
        if (warmupHist.length === 0 || (now - warmupHist[warmupHist.length - 1].t) >= 5000) {
            warmupHist.push({
                t: now,
                oil: oilTempValid ? rawOilTemp : -999,
                wat: waterTempValid ? rawWaterTemp : -999,
                atf: atfTempValid ? rawAtfTemp : -999
            });
            while (warmupHist.length > 24) warmupHist.shift();
        }
        // Baseline N55 + ZF 8HP45 warm-up slopes (~5.5 C/min oil, ~7.5 C/min H2O, ~3.2 C/min 8HP ATF)
        var rOil = 5.5, rWat = 7.5, rAtf = 3.2;
        if (warmupHist.length >= 2) {
            var old = warmupHist[0];
            var dtMin = (now - old.t) / 60000.0;
            if (dtMin >= 0.4) {
                var w = Math.min(0.75, dtMin / 2.0);
                if (oilTempValid && old.oil > -900 && (rawOilTemp - old.oil) >= 2.0) {
                    rOil = rOil * (1.0 - w) + Math.max(1.5, Math.min(14.0, (rawOilTemp - old.oil) / dtMin)) * w;
                }
                if (waterTempValid && old.wat > -900 && (rawWaterTemp - old.wat) >= 2.0) {
                    rWat = rWat * (1.0 - w) + Math.max(2.0, Math.min(18.0, (rawWaterTemp - old.wat) / dtMin)) * w;
                }
                if (atfTempValid && old.atf > -900 && (rawAtfTemp - old.atf) >= 2.0) {
                    rAtf = rAtf * (1.0 - w) + Math.max(1.0, Math.min(10.0, (rawAtfTemp - old.atf) / dtMin)) * w;
                }
            }
        }
        var eta = Math.max(remOil / rOil, Math.max(remWat / rWat, remAtf / rAtf));
        if (!isFinite(eta) || eta < 0.8) warmupEtaText = "<1 MIN";
        else warmupEtaText = "~" + Math.min(30, Math.ceil(eta)) + " MIN";
    }

    function refreshActiveAlarms() {
        if (!g || typeof mTranslationId === "undefined" || !mTranslationId || !mTranslationId.item) return;
        var tbl = mTranslationId.item.mAlarmTables;
        var stateArr = g.alarmTable;
        if (!tbl || !stateArr) return;
        var out = [];
        for (var i = 0; i < tbl.length && out.length < 4; i++) {
            var aid = Number(tbl[i]);
            var st = Number(stateArr[aid]) || 0;
            if (st > 0) out.push({ alarmId: aid, alarmState: st });
        }
        activeAlarms = out;
    }

    // Main 10 Hz telemetry + OBD HTTP poll timer (active ONLY when LOGGING theme is active!)
    Timer {
        id: sampleTimer
        interval: 100
        repeat: true
        running: root.loggingActive && g !== null && Number(g.splashEnd) !== 0
        property int subTick: 0
        onTriggered: {
            updatePeaksAndAlarms();
            pollObdDaemon();
            subTick++;
            if (subTick % 10 === 0) {
                updateWarmupEta(Date.now());
            }
        }
    }

    Timer {
        id: flashTimer
        interval: 110
        repeat: true
        running: root.visible && (shiftFlashActive || heroAlertActive || throttleCut || boostOvershootRed || csvActive || activeAlarms.length > 0)
        property int tick: 0
        onTriggered: {
            tick++;
            shiftFlashOn = !shiftFlashOn;
            if (tick % 5 === 0) recDotOn = !recDotOn;
        }
    }

    Timer {
        id: resetToastTimer
        interval: 1800
        repeat: false
        onTriggered: showResetToast = false
    }

    Connections {
        target: g
        onAlarmChangedChanged: refreshActiveAlarms()
        onSwcChangedChanged: {
            if (!root.visible || !g || Number(g.menuBarIndex) !== 0) return;
            var k = Number(g.swcKey);
            var s = Number(g.swcState);
            if (k === Number(g.swcModes) || k === Number(g.swcSingleDn)) {
                if (s === 1) {
                    bcPressWasHold = false;
                } else if (s === 2) {
                    bcPressWasHold = true;
                } else if (s === 0 && !bcPressWasHold) {
                    var now = Date.now();
                    if (now - lastBcClickMs < 750) {
                        resetPeaksAndHold();
                        lastBcClickMs = 0;
                    } else {
                        lastBcClickMs = now;
                    }
                }
            }
        }
    }

    Component.onCompleted: {
        refreshActiveAlarms();
        updatePeaksAndAlarms();
        updateWarmupEta(Date.now());
    }

    // =========================================================================
    // VISUAL LAYER — LOGGING v5.0.2 (1920 x 720, Pure Black High Contrast)
    // =========================================================================
    Rectangle {
        anchors.fill: parent
        color: "#000000"
    }

    // BMW M 3-color accent stripe (x: 440..1480, y: 6..9)
    Row {
        x: 440; y: 6; width: 1040; height: 3
        Rectangle { width: 347; height: 3; color: "#0080D6" }
        Rectangle { width: 346; height: 3; color: "#1A2D7C" }
        Rectangle { width: 347; height: 3; color: "#E21F26" }
    }

    // =========================================================================
    // SLIM TOP STRIP (x: 435..1485, y: 10..39)
    // =========================================================================
    Item {
        id: topBar
        x: 435; y: 10; width: 1050; height: 29

        // Left: Turn Left + Clock + Out Temp + THOR Live Pill + DME DTC + native alarms
        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\u25C4"
                font.pixelSize: 24; font.bold: true
                color: (g && Number(g.turnLeftLight) !== 0) ? "#00E676" : "#333333"
            }

            Rectangle {
                height: 26; width: clkTxt.implicitWidth + 16; radius: 5
                color: "#151515"; border.width: 1; border.color: "#383838"
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    id: clkTxt; anchors.centerIn: parent
                    text: (g && g.rtcTime) ? String(g.rtcTime) : "--:--"
                    color: "#D4D4D4"; font.family: fLabel; font.pixelSize: 13
                }
            }

            Rectangle {
                height: 26; width: outTxt.implicitWidth + 16; radius: 5
                color: "#151515"; border.width: 1; border.color: "#383838"
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    id: outTxt; anchors.centerIn: parent
                    text: outTempValid ? ((rawOutTemp > 0 ? "+" : "") + rawOutTemp.toFixed(1) + "\u00B0C") : "--\u00B0C"
                    color: (outTempValid && rawOutTemp <= 3.0) ? "#38BDF8" : "#D4D4D4"
                    font.family: fLabel; font.pixelSize: 13
                }
            }

            // THOR Wi-Fi OBD status + Hz pill
            Rectangle {
                height: 26; width: thorRow.implicitWidth + 16; radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: dmeLive ? "#0A2218" : (egsLive ? "#2B1B05" : "#151515")
                border.width: 1
                border.color: dmeLive ? "#22C55E" : (egsLive ? "#F59E0B" : "#383838")
                Row {
                    id: thorRow
                    anchors.centerIn: parent
                    spacing: 5
                    Rectangle {
                        width: 8; height: 8; radius: 4
                        anchors.verticalCenter: parent.verticalCenter
                        color: dmeLive ? "#22C55E" : (egsLive ? "#F59E0B" : (obdThorOk ? "#38BDF8" : (obdDaemonReachable ? "#0EA5E9" : "#525252")))
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: dmeLive ? ("THOR " + Math.round(obdHz) + "Hz") : (egsLive ? "THOR 8HP" : (obdThorOk ? "THOR ECU?" : (obdDaemonReachable ? "THOR WIFI" : "THOR OFF")))
                        color: dmeLive ? "#4ADE80" : (egsLive ? "#FDE68A" : (obdDaemonReachable ? "#7DD3FC" : "#8C8C8C"))
                        font.family: fLabel; font.pixelSize: 12
                    }
                }
            }

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                visible: activeAlarms.length > 0
                Repeater {
                    model: activeAlarms.length
                    Image {
                        property var entry: activeAlarms[index]
                        width: 24; height: 24
                        fillMode: Image.PreserveAspectFit
                        source: g ? (g.mRccPrefix + "images/alarm/" + entry.alarmId + ".png") : ""
                        opacity: (entry.alarmState === 2) ? (shiftFlashOn ? 1.0 : 0.15) : 1.0
                    }
                }
            }
        }

        // Center: Per-gear Shift Target pill (flashes CAMBIA ORA on shift!)
        Rectangle {
            anchors.centerIn: parent
            height: 26
            width: shiftTopTxt.implicitWidth + 26
            radius: 5
            color: (shiftFlashActive && shiftFlashOn) ? "#DC2626" : (shiftFlashActive ? "#7F1D1D" : "#121212")
            border.width: shiftFlashActive ? 2 : 1
            border.color: (shiftFlashActive && shiftFlashOn) ? "#FFFFFF" : (shiftFlashActive ? "#FF2A36" : "#323232")

            Text {
                id: shiftTopTxt
                anchors.centerIn: parent
                text: shiftFlashActive
                    ? ("\u25B2 CAMBIA ORA (" + liveGear + ") \u25B2")
                    : ("SHIFT " + liveGear + ": " + (shiftRpm / 1000.0).toFixed(1) + "K RPM" + (cappedByAtf ? " (8HP)" : ""))
                color: shiftFlashActive ? "#FFFFFF" : (cappedByAtf ? "#00C8FF" : "#9CA3AF")
                font.family: fLabel
                font.pixelSize: shiftFlashActive ? 13 : 12
                font.bold: shiftFlashActive
            }
        }

        // Right: DME DTC pill + Drive Mode + USB REC status + Turn Right
        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7

            // DME DTC status pill (read-only UDS 0x19 0x02 0x0C)
            Rectangle {
                visible: dtcLive
                height: 26; width: dtcPillTxt.implicitWidth + 16; radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: dtcIsRed ? "#3B0A0D" : (dtcHasErrors ? "#2B1B05" : "#0A2218")
                border.width: 1
                border.color: dtcIsRed ? "#EF4444" : (dtcHasErrors ? "#F59E0B" : "#166534")
                Text {
                    id: dtcPillTxt
                    anchors.centerIn: parent
                    text: dtcPillText
                    color: dtcIsRed ? "#FCA5A5" : (dtcHasErrors ? "#FDE68A" : "#4ADE80")
                    font.family: fLabel; font.pixelSize: 12; font.bold: dtcHasErrors
                }
            }

            Rectangle {
                visible: driveModeStr.length > 0
                height: 26; width: modeTxt.implicitWidth + 16; radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: isSportMode ? "#2E1014" : (isEcoMode ? "#0E2036" : "#151515")
                border.width: 1
                border.color: isSportMode ? "#E21F26" : (isEcoMode ? "#38BDF8" : "#383838")
                Text {
                    id: modeTxt; anchors.centerIn: parent
                    text: driveModeStr
                    color: isSportMode ? "#FF4D57" : (isEcoMode ? "#38BDF8" : "#E5E5E5")
                    font.family: fLabel; font.pixelSize: 13; font.bold: true
                }
            }

            Rectangle {
                height: 26; width: recRow.implicitWidth + 16; radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: csvActive ? "#2D1114" : "#151515"
                border.width: 1
                border.color: csvActive ? "#EF4444" : "#383838"
                Row {
                    id: recRow
                    anchors.centerIn: parent
                    spacing: 5
                    Rectangle {
                        width: 8; height: 8; radius: 4
                        anchors.verticalCenter: parent.verticalCenter
                        color: csvActive ? (recDotOn ? "#EF4444" : "#5B1418") : "#3A3A3A"
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: csvActive ? ("REC " + formatDuration(csvElapsedSec)) : (csvFullStop ? "USB FULL" : "USB LOG")
                        color: csvActive ? "#FCA5A5" : "#8C8C8C"
                        font.family: fLabel; font.pixelSize: 12
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\u25BA"
                font.pixelSize: 24; font.bold: true
                color: (g && Number(g.turnRightLight) !== 0) ? "#00E676" : "#333333"
            }
        }
    }

    // =========================================================================
    // MAXI RPM PANEL + INTEGRATED SHIFT INDICATOR (x: 340..1580, y: 43..163, h: 120)
    // =========================================================================
    Rectangle {
        id: rpmPanel
        x: 340; y: 43; width: 1240; height: 120
        radius: 10
        border.width: (shiftFlashActive && shiftFlashOn) ? 3 : (shiftFlashActive ? 2 : 1)
        border.color: (shiftFlashActive && shiftFlashOn) ? "#FFFFFF" : (shiftFlashActive ? "#FF2A36" : (liveRpm >= shiftWarnRpm ? "#F59E0B" : "#363636"))
        gradient: Gradient {
            GradientStop { position: 0.0; color: (shiftFlashActive && shiftFlashOn) ? "#4B0910" : (shiftFlashActive ? "#2B060A" : "#151515") }
            GradientStop { position: 1.0; color: (shiftFlashActive && shiftFlashOn) ? "#210508" : "#0A0A0A" }
        }

        // Integrated top shift strobe bar
        Rectangle {
            visible: shiftFlashActive || liveRpm >= shiftWarnRpm
            x: 4; y: 3; width: parent.width - 8; height: shiftFlashActive ? 8 : 5; radius: 4
            color: shiftFlashActive ? (shiftFlashOn ? "#FF2A36" : "#7F1D1D") : "#F59E0B"
            Rectangle {
                visible: shiftFlashActive && shiftFlashOn
                anchors.centerIn: parent
                width: parent.width * 0.68; height: 5; radius: 2
                color: "#FFFFFF"
            }
        }

        // Left: Ticks 0..8 + top shift triangle marker + 64 TALL skewed segments (NO dashed line!)
        Item {
            id: rpmBarWrap
            x: 18; y: 10; width: 964; height: 104

            Item {
                id: tickRow
                x: 0; y: 0; width: parent.width; height: 20
                Repeater {
                    model: 9
                    Text {
                        property int vr: index * 1000
                        text: String(index)
                        font.family: fLabel
                        font.pixelSize: 15
                        font.bold: vr >= shiftRpm
                        color: (shiftFlashActive && shiftFlashOn) ? "#FFFFFF"
                             : (vr >= shiftRpm ? "#EF4444" : (vr >= shiftWarnRpm ? "#F59E0B" : "#8C8C8C"))
                        y: 0
                        x: index === 0 ? 0 : (index === 8 ? (tickRow.width - implicitWidth) : (tickRow.width * index / 8.0) - (implicitWidth / 2))
                    }
                }

                // Clean top shift marker triangle (NO vertical line across bars!)
                Text {
                    text: "\u25BC"
                    font.pixelSize: 13
                    color: (shiftFlashActive && shiftFlashOn) ? "#FFFFFF" : (cappedByAtf ? "#00C8FF" : "#FF9E0B")
                    x: Math.max(0, Math.min(tickRow.width - implicitWidth, (tickRow.width * (shiftRpm / rpmMax)) - implicitWidth / 2))
                    y: 7
                }
            }

            Item {
                id: segContainer
                x: 2; y: 20; width: parent.width - 4; height: 82
                readonly property int peakSegIdx: peakRpm > 200
                    ? Math.min(numRpmSegs - 1, Math.max(0, Math.round((peakRpm / rpmMax) * numRpmSegs) - 1))
                    : -1
                readonly property real segStep: width / numRpmSegs

                Repeater {
                    model: numRpmSegs
                    Rectangle {
                        property real segRpm: ((index + 1) / numRpmSegs) * rpmMax
                        property bool isActive: liveRpm > 0 && segRpm <= liveRpm
                        property bool isPeak: (index === segContainer.peakSegIdx) && !isActive
                        property string litCol: (shiftFlashActive && shiftFlashOn)
                            ? (segRpm >= shiftWarnRpm ? "#FFFFFF" : "#FF2A36")
                            : (segRpm >= shiftRpm ? "#FF2A36" : (segRpm >= shiftWarnRpm ? "#FF9E0B" : "#00D4FF"))
                        property string dimCol: segRpm >= shiftRpm ? "#2A0D10" : (segRpm >= shiftWarnRpm ? "#261B0A" : "#181818")
                        property int barH: index < 10 ? 56 : Math.min(82, Math.round(56 + (index - 10) * 0.49))

                        x: index * segContainer.segStep
                        y: segContainer.height - barH
                        width: Math.max(6, segContainer.segStep - 3)
                        height: barH
                        radius: 2
                        color: isActive ? litCol : (isPeak ? "#FFFFFF" : dimCol)

                        transform: Matrix4x4 {
                            matrix: Qt.matrix4x4(
                                1, -0.18, 0, 4,
                                0,  1,    0, 0,
                                0,  0,    1, 0,
                                0,  0,    0, 1
                            )
                        }
                    }
                }
            }
        }

        // Right: Huge RPM numeric readout + integrated SHIFT! pill or LIM/PEAK
        Item {
            anchors.right: parent.right
            anchors.rightMargin: 16
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 234

            Text {
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: 16
                text: String(liveRpm)
                color: (shiftFlashActive && !shiftFlashOn) ? "#FF4D57" : "#FFFFFF"
                font.family: fNumber
                font.pixelSize: 46
            }

            // Big unmistakable SHIFT! pill when at optimal shift point
            Rectangle {
                visible: shiftFlashActive
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 9
                width: 214; height: 38; radius: 6
                color: shiftFlashOn ? "#FFFFFF" : "#DC2626"
                border.width: 2
                border.color: shiftFlashOn ? "#FF2A36" : "#FFFFFF"
                Text {
                    anchors.centerIn: parent
                    text: "SHIFT!"
                    color: shiftFlashOn ? "#B91C1C" : "#FFFFFF"
                    font.family: fLabel
                    font.pixelSize: 23
                    font.bold: true
                    font.letterSpacing: 2
                }
            }

            // Calm state: LIM + RPM + PEAK
            Row {
                visible: !shiftFlashActive
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 10
                spacing: 8
                Text {
                    visible: warmupValid && rpmRedStart < 7000
                    text: "LIM " + (rpmRedStart / 1000.0).toFixed(1) + "K"
                    color: cappedByAtf ? "#00C8FF" : "#FF4D57"
                    font.family: fBody; font.bold: true; font.pixelSize: 14
                }
                Text {
                    text: "RPM"
                    color: "#B8B8B8"; font.family: fBody; font.pixelSize: 14
                }
                Row {
                    spacing: 4
                    Text { text: "PEAK"; color: "#B8B8B8"; font.family: fBody; font.pixelSize: 14 }
                    Text { text: String(peakRpm); color: "#FF9E0B"; font.family: fBody; font.bold: true; font.pixelSize: 14 }
                }
            }
        }
    }

    // =========================================================================
    // LEFT COLUMN — THERMAL TRINITY (OIL + H2O + 8HP ATF) + FUEL TANK (y: 168..668)
    // Stepped outer edge follows real F10 bezel curve from 2026-11-27 photo
    // =========================================================================
    Item {
        x: 0; y: 168; width: 654; height: 500

        // Row 1: OIL TEMP (inset x=135 to clear upper-left F10 bezel curve)
        MetricCard {
            x: 135; y: 0; width: 519; height: 118
            fontLabel: fLabel; fontNumber: fNumber; fontBody: fBody
            labelText: "OIL TEMP"
            validData: oilTempValid
            alertState: oilOverRed
            alertFlash: shiftFlashOn
            valueText: oilTempValid ? String(Math.round(rawOilTemp)) : "--"
            unitText: "\u00B0C"
            peakLabel: "MAX"
            peakValue: maxOilTemp > -900 ? (Math.round(maxOilTemp) + "\u00B0") : "--"
            fillPercent: oilTempPct
            accentColor: !oilTempValid ? "#3A3A3A" : (oilOverRed ? "#EF4444" : (rawOilTemp >= 120 ? "#F59E0B" : (rawOilTemp < 90 ? "#00C8FF" : "#22C55E")))
            valueColor: oilOverRed ? "#FF4D57" : "#FFFFFF"
            scaleLabels: ["20\u00B0", "60\u00B0", "100\u00B0", "140\u00B0"]
        }

        // Row 2: COOLANT H2O (inset x=45 to clear mid-upper bezel curve)
        MetricCard {
            x: 45; y: 127; width: 609; height: 118
            fontLabel: fLabel; fontNumber: fNumber; fontBody: fBody
            labelText: "COOLANT H2O"
            validData: waterTempValid
            alertState: watOverRed
            alertFlash: shiftFlashOn
            valueText: waterTempValid ? String(Math.round(rawWaterTemp)) : "--"
            unitText: "\u00B0C"
            peakLabel: "MAX"
            peakValue: maxWaterTemp > -900 ? (Math.round(maxWaterTemp) + "\u00B0") : "--"
            fillPercent: waterTempPct
            accentColor: !waterTempValid ? "#3A3A3A" : (watOverRed ? "#EF4444" : (rawWaterTemp >= 107 ? "#F59E0B" : (!watWarm ? "#00C8FF" : "#22C55E")))
            valueColor: watOverRed ? "#FF4D57" : "#FFFFFF"
            scaleLabels: ["20\u00B0", "60\u00B0", "80\u00B0", "120\u00B0"]
        }

        // Row 3: 8HP OIL TEMP (real ZF 8HP45 EGS 0xDA12 via THOR)
        MetricCard {
            x: 30; y: 254; width: 624; height: 118
            fontLabel: fLabel; fontNumber: fNumber; fontBody: fBody
            labelText: "8HP OIL TEMP"
            validData: atfTempValid
            alertState: atfOverRed
            alertFlash: shiftFlashOn
            valueText: atfTempValid ? String(Math.round(rawAtfTemp)) : "--"
            unitText: "\u00B0C"
            peakLabel: "MAX"
            peakValue: maxAtfTemp > -900 ? (Math.round(maxAtfTemp) + "\u00B0") : "--"
            fillPercent: atfTempPct
            accentColor: !atfTempValid ? "#3A3A3A" : (atfOverRed ? "#EF4444" : (rawAtfTemp >= 105 ? "#F59E0B" : (rawAtfTemp < 70 ? "#00C8FF" : "#22C55E")))
            valueColor: atfOverRed ? "#FF4D57" : "#FFFFFF"
            scaleLabels: ["20\u00B0", "70\u00B0", "105\u00B0", "135\u00B0"]
        }

        // Row 4: FUEL TANK
        MetricCard {
            x: 45; y: 381; width: 609; height: 118
            fontLabel: fLabel; fontNumber: fNumber; fontBody: fBody
            labelText: "FUEL TANK"
            validData: fuelValid
            valueText: fuelValid ? String(rawFuelPct) : "--"
            unitText: "%"
            peakLabel: (totalFuelLiters > 0 ? (totalFuelLiters + " L \u2022 ") : "") + "DTE"
            peakValue: dteValid ? (rawDte + " km") : "---"
            fillPercent: fuelValid ? rawFuelPct : 0
            accentColor: !fuelValid ? "#3A3A3A" : (rawFuelPct <= 15 ? "#EF4444" : (rawFuelPct <= 25 ? "#F59E0B" : "#00D4FF"))
            valueColor: rawFuelPct <= 15 ? "#FF4D57" : "#FFFFFF"
            scaleLabels: ["E", "1/4", "1/2", "3/4", "F"]
        }
    }

    // =========================================================================
    // CENTER COLUMN — HERO (GEAR + SPEED + SHIFT FLASH!) + CYL 1-6 PANEL
    // =========================================================================
    Item {
        x: 666; y: 168; width: 588; height: 500

        // HERO BOX (h: 286)
        Rectangle {
            id: heroBox
            x: 0; y: 0; width: 588; height: 286
            radius: 12
            border.width: (heroAlertActive || shiftFlashActive) ? 2 : 1
            border.color: heroAlertActive
                ? (shiftFlashOn ? "#FF2A36" : "#991B1B")
                : (shiftFlashActive ? (shiftFlashOn ? "#FFFFFF" : "#FF2A36") : "#3A3A3A")
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#121212" }
                GradientStop { position: 1.0; color: "#070707" }
            }

            // Left: GEAR frame — ALSO flashes SHIFT! in center for high-visibility shift alert!
            Rectangle {
                id: gearFrame
                x: 12; y: 12; width: 216; height: 262
                radius: 12
                color: (shiftFlashActive && shiftFlashOn) ? "#DC2626" : "#080808"
                border.width: (shiftFlashActive && shiftFlashOn) ? 3 : 2
                border.color: (shiftFlashActive && shiftFlashOn) ? "#FFFFFF" : ((shiftFlashActive || heroAlertActive) ? "#FF2A36" : "#FF9E0B")

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: 10
                    color: (shiftFlashActive && shiftFlashOn) ? "#33FFFFFF" : ((shiftFlashActive || heroAlertActive) ? "#28FF2A36" : "#18FF9E0B")
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 18
                    text: shiftFlashActive ? "SHIFT!" : "GEAR"
                    color: (shiftFlashActive && shiftFlashOn) ? "#FFFFFF" : ((shiftFlashActive || heroAlertActive) ? "#FF4D57" : "#F59E0B")
                    font.family: fLabel
                    font.pixelSize: shiftFlashActive ? 21 : 17
                    font.bold: shiftFlashActive
                    font.letterSpacing: 3
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: 16
                    text: liveGear
                    color: "#FFFFFF"
                    font.family: fNumber
                    font.pixelSize: liveGear.length > 2 ? 66 : (liveGear.length === 1 ? 104 : 92)
                }
            }

            // Right: Speed + Priority Safety Alert OR Shift Banner + 8HP Cold Pill
            Item {
                x: 236; y: 12; width: 340; height: 262

                // Critical safety alert banner (priority 1)
                Rectangle {
                    visible: heroAlertActive
                    z: 20
                    anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
                    height: 38; radius: 6
                    color: shiftFlashOn ? "#DDDC2626" : "#DD991B1B"
                    border.width: 1; border.color: "#FF6B73"
                    Row {
                        anchors.centerIn: parent; spacing: 8
                        Rectangle {
                            width: 20; height: 20; radius: 10; anchors.verticalCenter: parent.verticalCenter; color: "#FFFFFF"
                            Text { anchors.centerIn: parent; text: "!"; color: "#B91C1C"; font.family: fLabel; font.pixelSize: 14; font.bold: true }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: heroAlertText
                            color: "#FFFFFF"; font.family: fLabel; font.pixelSize: 15; font.bold: true
                        }
                    }
                }

                // Optimal Shift Banner (priority 2, when no safety alert)
                Rectangle {
                    visible: !heroAlertActive && shiftFlashActive
                    z: 18
                    anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
                    height: 38; radius: 6
                    color: shiftFlashOn ? "#E0DC2626" : "#CC7F1D1D"
                    border.width: shiftFlashOn ? 2 : 1; border.color: "#FFFFFF"
                    Text {
                        anchors.centerIn: parent
                        text: "CAMBIA MARCIA (" + (shiftRpm / 1000.0).toFixed(1) + "K)"
                        color: "#FFFFFF"; font.family: fLabel; font.pixelSize: 16; font.bold: true
                    }
                }

                // Door-open banner (priority 3)
                Rectangle {
                    visible: !heroAlertActive && !shiftFlashActive && openDoorsText.length > 0
                    z: 15
                    anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
                    height: 30; radius: 6
                    color: "#DD7F1D1D"; border.width: 1; border.color: "#EF4444"
                    Text {
                        anchors.centerIn: parent
                        text: openDoorsText
                        color: "#FEF2F2"; font.family: fLabel; font.pixelSize: 12
                    }
                }

                Text {
                    visible: !heroAlertActive && !shiftFlashActive && openDoorsText.length === 0
                    anchors.right: parent.right; anchors.top: parent.top; anchors.topMargin: 12
                    text: "SPEED"
                    color: "#8C8C8C"; font.family: fLabel; font.pixelSize: 17; font.letterSpacing: 2.5
                }

                Text {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: 2
                    text: String(liveSpeed)
                    color: "#FFFFFF"
                    font.family: fNumber
                    font.pixelSize: 112
                }

                // Bottom row inside Speed block: 8HP Cold pill (left) + KM/H (right)
                Rectangle {
                    visible: atfTempValid && !atfWarm
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    height: 28; width: coldAtfTxt.implicitWidth + 20; radius: 5
                    color: "#082F49"; border.width: 1; border.color: "#00C8FF"
                    Text {
                        id: coldAtfTxt; anchors.centerIn: parent
                        text: "8HP FREDDO (" + Math.round(rawAtfTemp) + "\u00B0)"
                        color: "#00C8FF"; font.family: fLabel; font.pixelSize: 13
                    }
                }

                Text {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    text: (g && Number(g.metricSystem) === 0) ? "MPH" : "KM/H"
                    color: "#00D4FF"; font.family: fLabel; font.pixelSize: 20; font.letterSpacing: 1.5
                }
            }
        }

        // CENTER BOTTOM: CYL 1-6 ANTICIPO & MISFIRE PANEL (y: 296, h: 203)
        Rectangle {
            x: 0; y: 296; width: 588; height: 203
            radius: 8
            border.width: cylRed ? 2 : 1
            border.color: cylRed ? (shiftFlashOn ? "#FF2A36" : "#991B1B") : (cylAmb ? "#F59E0B" : "#363636")
            gradient: Gradient {
                GradientStop { position: 0.0; color: cylRed ? "#2A090C" : (cylAmb ? "#211708" : "#161616") }
                GradientStop { position: 1.0; color: cylRed ? "#140406" : (cylAmb ? "#110B04" : "#0D0D0D") }
            }

            Rectangle {
                width: 4; anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                anchors.topMargin: 2; anchors.bottomMargin: 2; radius: 2
                color: !dmeLive ? "#3A3A3A" : (cylRed ? "#EF4444" : (cylAmb ? "#F59E0B" : "#22C55E"))
            }

            // Panel header
            Item {
                x: 16; y: 7; width: 556; height: 26
                Text {
                    anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                    text: "CYL 1\u20136 \u2022 ANTICIPO & MISFIRE"
                    color: cylRed ? "#FCA5A5" : (cylAmb ? "#FDE68A" : "#B8B8B8")
                    font.family: fLabel; font.pixelSize: 15
                }
                Rectangle {
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    height: 23; width: cylStTxt.implicitWidth + 18; radius: 4
                    color: !dmeLive ? "#151515" : (cylRed ? "#5C0F14" : (cylAmb ? "#3A2306" : "#0A2218"))
                    border.width: 1
                    border.color: !dmeLive ? "#383838" : (cylRed ? "#FF2A36" : (cylAmb ? "#F59E0B" : "#22C55E"))
                    Text {
                        id: cylStTxt; anchors.centerIn: parent
                        text: !dmeLive
                            ? (!obdDaemonReachable
                                ? ("DMN OFF " + diagShellBackend + "#" + diagShellStarts + " x" + obdLastXhrStatus)
                                : (obdThorOk
                                    ? ("THOR " + obdStatus)
                                    : (obdWifiState.length > 0 ? ("WF " + obdWifiState) : ("THOR " + obdStatus))))
                            : (cylRed ? ("ALLARME C" + (misfRed ? maxMisfCyl : worstKnockCyl))
                            : (cylAmb ? (knockAmb ? ("ATTENZIONE \u2022 " + worstKnockVal.toFixed(1) + "\u00B0") : ("MISF TOT " + obdMisfTot))
                            : (obdMisfTot > 0 ? ("OK \u2022 IDLE " + obdMisfTot) : "OK \u2022 0 MISF")))
                        color: !dmeLive ? (obdDaemonReachable ? "#7DD3FC" : "#8C8C8C") : (cylRed ? "#FFFFFF" : (cylAmb ? "#FDE68A" : "#4ADE80"))
                        font.family: fLabel; font.pixelSize: 12
                    }
                }
            }

            // 6 Cylinder tiles (C1..C6): 6*88 + 5*6 = 558 inside 588
            Row {
                x: 15; y: 39; spacing: 6
                Repeater {
                    model: 6
                    Rectangle {
                        property real kVal: dmeLive ? (Number(obdCorr[index]) || 0.0) : 0.0
                        property int mVal: dmeLive ? (Number(obdMisf[index]) || 0) : 0
                        property bool kRed: dmeLive && kVal <= -4.6
                        property bool kAmb: dmeLive && !kRed && kVal <= -2.6
                        property bool mRed: dmeLive && mVal >= 3
                        property bool mAmb: dmeLive && !mRed && mVal >= 1 && misfLoadActive
                        property bool tRed: kRed || mRed
                        property bool tAmb: !tRed && (kAmb || mAmb)

                        width: 88; height: 154; radius: 6
                        color: tRed ? "#2B080B" : (tAmb ? "#211505" : "#0B0B0B")
                        border.width: tRed ? 2 : 1
                        border.color: tRed ? "#FF2A36" : (tAmb ? "#F59E0B" : "#2D2D2D")

                        // C1..C6 Header
                        Rectangle {
                            x: 2; y: 2; width: parent.width - 4; height: 25; radius: 4
                            color: tRed ? "#7F1D1D" : (tAmb ? "#452806" : "#161616")
                            Text {
                                anchors.centerIn: parent
                                text: "C" + (index + 1)
                                color: tRed ? "#FFFFFF" : (tAmb ? "#FDE68A" : "#D4D4D4")
                                font.family: fLabel; font.pixelSize: 15
                            }
                        }

                        // CORR label + value + severity bar
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter; y: 31
                            text: "CORR"
                            color: kRed ? "#FCA5A5" : "#8C8C8C"
                            font.family: fBody; font.pixelSize: 11
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter; y: 48
                            text: !dmeLive ? "--" : (kVal < -0.05 ? (kVal.toFixed(1) + "\u00B0") : "0.0\u00B0")
                            color: !dmeLive ? "#6B6B6B" : (kRed ? "#FF4D57" : (kAmb ? "#F59E0B" : (kVal > -0.05 ? "#4ADE80" : "#D4D4D4")))
                            font.family: fNumber; font.pixelSize: 17
                        }
                        Rectangle {
                            x: 8; y: 76; width: parent.width - 16; height: 7; radius: 3
                            color: "#1B1B1B"
                            Rectangle {
                                property real kFrac: Math.min(1.0, Math.abs(kVal) / 8.0)
                                visible: dmeLive && kFrac > 0.02
                                x: 0; y: 0; height: 7; radius: 3
                                width: Math.max(4, Math.round(parent.width * kFrac))
                                color: kRed ? "#EF4444" : (kAmb ? "#F59E0B" : "#22C55E")
                            }
                        }

                        // Divider
                        Rectangle {
                            x: 6; y: 90; width: parent.width - 12; height: 1
                            color: tRed ? "#5C1A20" : "#262626"
                        }

                        // MISF label + counter pill
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter; y: 95
                            text: "MISF"
                            color: mRed ? "#FCA5A5" : "#8C8C8C"
                            font.family: fBody; font.pixelSize: 11
                        }
                        Rectangle {
                            x: 10; y: 113; width: parent.width - 20; height: 33; radius: 5
                            color: mRed ? "#DC2626" : (mAmb ? "#452806" : "transparent")
                            border.width: (mRed || mAmb) ? 1 : 0
                            border.color: mRed ? "#FF8A90" : "#F59E0B"
                            Text {
                                anchors.centerIn: parent
                                text: dmeLive ? String(mVal) : "-"
                                color: !dmeLive ? "#6B6B6B" : (mRed ? "#FFFFFF" : (mAmb ? "#FDE68A" : (mVal > 0 ? "#9CA3AF" : "#4ADE80")))
                                font.family: fNumber; font.pixelSize: 24
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // RIGHT COLUMN — WARM-UP TRINITY / FARFALLA + BOOST + OIL PRESS + MOTORE & LOG
    // Stepped outer edge mirrors left column for real F10 bezel curve
    // =========================================================================
    Item {
        x: 1266; y: 168; width: 654; height: 500

        // Row 1A (cold): WARM-UP TRINITA (Oil >= 90, H2O >= 80, 8HP >= 70)
        Rectangle {
            visible: !trinityWarm
            x: 0; y: 0; width: 519; height: 118
            radius: 8; border.width: 1; border.color: "#363636"
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#161616" }
                GradientStop { position: 1.0; color: "#0D0D0D" }
            }
            Rectangle {
                width: 4; anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                anchors.topMargin: 2; anchors.bottomMargin: 2; radius: 2
                color: "#00C8FF"
            }

            Row {
                x: 16; y: 7; spacing: 8
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "WARM-UP TRINIT\u00C0"
                    color: "#B8B8B8"; font.family: fLabel; font.pixelSize: 15
                }
                Rectangle {
                    visible: warmupValid
                    height: 20; width: etaTxt.implicitWidth + 14; radius: 3
                    anchors.verticalCenter: parent.verticalCenter
                    color: "#0A0A0A"; border.width: 1; border.color: "#383838"
                    Text { id: etaTxt; anchors.centerIn: parent; text: warmupEtaText; color: "#E5E5E5"; font.family: fLabel; font.pixelSize: 12 }
                }
            }

            Row {
                anchors.right: parent.right; anchors.rightMargin: 14; y: 3; spacing: 3
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: warmupValid ? String(warmupPct) : "--"
                    color: "#00C8FF"; font.family: fNumber; font.pixelSize: 28
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: 5
                    text: "%"; color: "#8C8C8C"; font.family: fLabel; font.pixelSize: 14
                }
            }

            // 3 Trinity status chips: OIL, H2O, 8HP (static delegates, zero QML churn)
            Row {
                x: 16; y: 35; spacing: 9

                Rectangle {
                    width: 156; height: 25; radius: 4
                    color: !oilTempValid ? "#121212" : (oilWarm ? "#0A2218" : "#082F49")
                    border.width: 1
                    border.color: !oilTempValid ? "#363636" : (oilWarm ? "#22C55E" : "#00C8FF")
                    Text {
                        anchors.centerIn: parent
                        text: !oilTempValid ? "OIL --" : ("OIL " + Math.round(rawOilTemp) + "\u00B0 " + (oilWarm ? "OK" : "<90\u00B0"))
                        color: !oilTempValid ? "#6B6B6B" : (oilWarm ? "#4ADE80" : "#38BDF8")
                        font.family: fLabel; font.pixelSize: 12
                    }
                }

                Rectangle {
                    width: 156; height: 25; radius: 4
                    color: !waterTempValid ? "#121212" : (watWarm ? "#0A2218" : "#082F49")
                    border.width: 1
                    border.color: !waterTempValid ? "#363636" : (watWarm ? "#22C55E" : "#00C8FF")
                    Text {
                        anchors.centerIn: parent
                        text: !waterTempValid ? "H2O --" : ("H2O " + Math.round(rawWaterTemp) + "\u00B0 " + (watWarm ? "OK" : "<80\u00B0"))
                        color: !waterTempValid ? "#6B6B6B" : (watWarm ? "#4ADE80" : "#38BDF8")
                        font.family: fLabel; font.pixelSize: 12
                    }
                }

                Rectangle {
                    width: 156; height: 25; radius: 4
                    color: !atfTempValid ? "#121212" : (atfWarm ? "#0A2218" : "#082F49")
                    border.width: 1
                    border.color: !atfTempValid ? "#363636" : (atfWarm ? "#22C55E" : "#00C8FF")
                    Text {
                        anchors.centerIn: parent
                        text: !atfTempValid ? "8HP --" : ("8HP " + Math.round(rawAtfTemp) + "\u00B0 " + (atfWarm ? "OK" : "<70\u00B0"))
                        color: !atfTempValid ? "#6B6B6B" : (atfWarm ? "#4ADE80" : "#38BDF8")
                        font.family: fLabel; font.pixelSize: 12
                    }
                }
            }

            // 24-segment warm-up bar
            Row {
                x: 16; y: 68; width: 487; height: 20; spacing: 3
                Repeater {
                    model: 24
                    Rectangle {
                        width: (487 - 23 * 3) / 24; height: 20; radius: 2
                        color: (warmupValid && warmupPct >= ((index + 1) / 24.0) * 100.0 - 2.0) ? "#00C8FF" : "#181818"
                    }
                }
            }

            Item {
                x: 16; y: 94; width: 487; height: 17
                Text { anchors.left: parent.left; text: "FREDDO"; color: "#00C8FF"; font.family: fBody; font.bold: true; font.pixelSize: 12 }
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: "OIL 90\u00B0 \u2022 H2O 80\u00B0 \u2022 8HP 70\u00B0"; color: "#8C8C8C"; font.family: fBody; font.bold: true; font.pixelSize: 12 }
                Text { anchors.right: parent.right; text: "PRONTO"; color: "#22C55E"; font.family: fBody; font.bold: true; font.pixelSize: 12 }
            }
        }

        // Row 1B (warm): FARFALLA / THROTTLE card with automatic TAGLIO DME detector
        MetricCard {
            visible: trinityWarm
            x: 0; y: 0; width: 519; height: 118
            fontLabel: fLabel; fontNumber: fNumber; fontBody: fBody
            labelText: "FARFALLA"
            validData: dmeLive
            alertState: throttleCut
            alertFlash: shiftFlashOn
            valueText: dmeLive ? String(Math.round(obdThrottlePct)) : "--"
            unitText: "%"
            peakLabel: throttleCut ? "TAGLIO" : "PED"
            peakValue: dmeLive ? (throttleCut ? ("PED " + Math.round(obdPedalPct) + "%") : (Math.round(obdPedalPct) + "%")) : "--"
            peakValueColor: throttleCut ? "#FFFFFF" : "#F5F5F5"
            fillPercent: dmeLive ? clampPct(obdThrottlePct) : 0
            accentColor: !dmeLive ? "#3A3A3A" : (throttleCut ? "#EF4444" : (obdThrottlePct >= 85 ? "#22C55E" : "#00D4FF"))
            valueColor: throttleCut ? "#FF4D57" : "#FFFFFF"
            scaleLabels: ["0%", "25%", "50%", "75%", "100%"]
        }

        // Row 2: BOOST REALE (real DME pre-TB gauge BAR + TGT + PK + OVB alert)
        MetricCard {
            x: 0; y: 127; width: 609; height: 118
            fontLabel: fLabel; fontNumber: fNumber; fontBody: fBody
            labelText: "BOOST REALE"
            validData: dmeLive
            alertState: boostOvershootRed
            alertFlash: shiftFlashOn
            valueText: dmeLive ? Math.max(0.0, obdBoostBar).toFixed(2) : "--"
            unitText: "BAR"
            peakLabel: boostOvershootRed ? "OVB" : "TGT"
            peakValue: dmeLive
                ? (boostOvershootRed
                    ? ("+" + boostDev.toFixed(2) + "b")
                    : (Math.max(0.0, obdBoostTgtBar).toFixed(2) + " \u2022 PK " + Math.max(0.0, obdBoostPkBar).toFixed(2)))
                : "--"
            fillPercent: dmeLive ? clampPct((Math.max(0.0, obdBoostBar) / boostMaxBar) * 100.0) : 0
            accentColor: !dmeLive ? "#3A3A3A" : (boostOvershootRed ? "#EF4444" : ((boostOvershootAmb || obdBoostBar >= 1.50) ? "#F59E0B" : (obdBoostBar >= 0.05 ? "#00D4FF" : "#6B7280")))
            valueColor: boostOvershootRed ? "#FF4D57" : "#FFFFFF"
            scaleLabels: ["0.0", "0.6", "1.2", "1.8 BAR"]
        }

        // Row 3: OIL PRESSURE (real DME BAR when THOR live, seamless MCU % fallback when offline)
        MetricCard {
            x: 0; y: 254; width: 624; height: 118
            fontLabel: fLabel; fontNumber: fNumber; fontBody: fBody
            labelText: "OIL PRESSURE"
            validData: oilPressValid
            alertState: oilPressAlarmActive
            alertFlash: shiftFlashOn
            valueText: !oilPressValid ? "--" : (oilPressUseBar ? obdOilPressBar.toFixed(1) : String(rawMcuOilPressPct))
            unitText: oilPressUseBar ? "BAR" : "%"
            peakLabel: oilPressAlarmActive
                ? (oilPressUseBar ? ("MIN " + oilPressCritBar.toFixed(1) + "b") : ("MIN " + oilPressCritPct + "%"))
                : (oilPressUseBar ? "TGT" : "MIN")
            peakValue: oilPressAlarmActive
                ? "BASSA!"
                : (oilPressUseBar
                    ? (obdOilPressTgtBar.toFixed(1) + " \u2022 MIN " + (obdOilPressMinBar > 0.05 ? obdOilPressMinBar.toFixed(1) : "--"))
                    : ((mcuOilPressValid && minMcuOilPress < 900) ? (minMcuOilPress + "%") : "--"))
            fillPercent: !oilPressValid ? 0 : (oilPressUseBar ? clampPct((obdOilPressBar / oilPressMaxBar) * 100.0) : rawMcuOilPressPct)
            accentColor: !oilPressValid ? "#3A3A3A" : (oilPressAlarmActive ? "#EF4444" : (oilPressWarnRaw ? "#F59E0B" : "#22C55E"))
            valueColor: oilPressAlarmActive ? "#FF4D57" : "#FFFFFF"
            scaleLabels: oilPressUseBar ? ["0.0", "2.0", "4.0", "6.0 BAR"] : ["0%", "25%", "50%", "100%"]
        }

        // Row 4: MOTORE & SESSION LOG (BATTERY + IAT AIR + AFR/LAM + USB MEM bar)
        Rectangle {
            id: motorLogBox
            property bool usbRed: usbMounted && usbPct >= 90.0
            property bool usbAmb: usbMounted && !usbRed && usbPct >= 75.0
            property string usbCol: !usbMounted ? "#6B6B6B" : (usbRed ? "#FF4D57" : (usbAmb ? "#F59E0B" : "#38BDF8"))
            property bool afrLeanRed: dmeLive && !obdLamCut && obdBoostBar > 0.70 && obdAfr > 13.5

            x: 0; y: 381; width: 609; height: 118
            radius: 8
            border.width: 1
            border.color: motorLogBox.usbRed ? "#EF4444" : "#363636"
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#161616" }
                GradientStop { position: 1.0; color: "#0D0D0D" }
            }

            Rectangle {
                width: 4; anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                anchors.topMargin: 2; anchors.bottomMargin: 2; radius: 2
                color: motorLogBox.usbRed ? "#EF4444" : (csvActive ? "#22C55E" : "#38BDF8")
            }

            // Header
            Item {
                x: 18; y: 6; width: 575; height: 24
                Text {
                    anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                    text: "MOTORE & SESSION LOG"
                    color: "#B8B8B8"; font.family: fLabel; font.pixelSize: 15; font.letterSpacing: 1.0
                }
                Text {
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    text: csvActive
                        ? ("REC \u2022 " + formatRowCount(csvRows))
                        : (usbMounted ? (csvFullStop ? "USB PIENA" : "USB PRONTA") : "NO USB")
                    color: csvActive ? "#FCA5A5" : (usbMounted ? "#4ADE80" : "#8C8C8C")
                    font.family: fLabel; font.pixelSize: 13
                }
            }

            // 4 Cells (2x2): 2*282 + 11 = 575
            Grid {
                x: 18; y: 34; columns: 2; rowSpacing: 6; columnSpacing: 11

                // Cell 1: BATTERY (V + IBS SoC % + IBS SoH % + bottom bar)
                Rectangle {
                    width: 282; height: 36; radius: 5
                    color: "#0A0A0A"; border.width: 1
                    border.color: (battIsRed || battSocRed || battSohRed) ? "#EF4444" : ((battIsAmber || battSocAmb || battSohAmb) ? "#F59E0B" : "#343434")

                    Row {
                        x: 10; y: 4; spacing: 6
                        Text {
                            text: battSohValid ? "BATT" : "BATTERY"
                            color: "#8C8C8C"; font.family: fLabel; font.pixelSize: 12
                        }
                        Text {
                            visible: battSohValid
                            text: "SOH " + obdBattSohPct + "%"
                            color: battSohRed ? "#FF4D57" : (battSohAmb ? "#F59E0B" : "#4ADE80")
                            font.family: fLabel; font.pixelSize: 12
                        }
                    }

                    Row {
                        anchors.right: parent.right; anchors.rightMargin: 10; y: 4; spacing: 8
                        Text {
                            visible: battSocValid
                            text: obdBattSocPct + "%"
                            color: battSocRed ? "#FF4D57" : (battSocAmb ? "#F59E0B" : "#4ADE80")
                            font.family: fNumber; font.pixelSize: 13
                        }
                        Text {
                            text: battValid ? (rawBatt.toFixed(1) + "V") : "--"
                            color: !battValid ? "#6B6B6B" : (battIsRed ? "#FF4D57" : (battIsAmber ? "#F59E0B" : "#4ADE80"))
                            font.family: fNumber; font.pixelSize: 13
                        }
                    }

                    Rectangle {
                        x: 10; y: 26; width: parent.width - 20; height: 5; radius: 2
                        color: "#1E1E1E"
                        Rectangle {
                            visible: battSocValid || battSohValid
                            x: 0; y: 0; height: 5; radius: 2
                            width: Math.max(4, Math.round(parent.width * clampPct(battBarPct) / 100.0))
                            color: battBarCol
                        }
                    }
                }

                // Cell 2: IAT AIR
                Rectangle {
                    width: 282; height: 36; radius: 5
                    color: "#0A0A0A"; border.width: 1; border.color: (dmeLive && obdIatC >= 60) ? "#7F1D1D" : "#343434"
                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        text: "IAT AIR"; color: "#8C8C8C"; font.family: fLabel; font.pixelSize: 14
                    }
                    Text {
                        anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        text: dmeLive ? (Math.round(obdIatC) + " \u00B0C") : "--"
                        color: !dmeLive ? "#6B6B6B" : (obdIatC >= 60 ? "#FF4D57" : (obdIatC >= 50 ? "#F59E0B" : (obdIatC < 35 ? "#38BDF8" : "#4ADE80")))
                        font.family: fNumber; font.pixelSize: 16
                    }
                }

                // Cell 3: AFR / LAM
                Rectangle {
                    width: 282; height: 36; radius: 5
                    color: "#0A0A0A"; border.width: 1; border.color: motorLogBox.afrLeanRed ? "#7F1D1D" : "#343434"
                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        text: "AFR / LAM"; color: "#8C8C8C"; font.family: fLabel; font.pixelSize: 14
                    }
                    Text {
                        anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        text: !dmeLive ? "--" : (obdLamCut ? "CUT" : obdAfr.toFixed(1))
                        color: !dmeLive ? "#6B6B6B" : (motorLogBox.afrLeanRed ? "#FF4D57" : (obdLamCut ? "#38BDF8" : "#E5E5E5"))
                        font.family: fNumber; font.pixelSize: 16
                    }
                }

                // Cell 4: USB MEM (% + GB free + fill bar + auto-rotate indicator)
                Rectangle {
                    width: 282; height: 36; radius: 5
                    color: motorLogBox.usbRed ? "#280709" : (motorLogBox.usbAmb ? "#211505" : "#0A0A0A")
                    border.width: 1
                    border.color: motorLogBox.usbRed ? "#EF4444" : (motorLogBox.usbAmb ? "#F59E0B" : "#343434")

                    Text {
                        x: 10; y: 4
                        text: usbRotatedCnt > 0 ? ("USB ROT\u00D7" + usbRotatedCnt) : "USB MEM"
                        color: motorLogBox.usbRed ? "#FCA5A5" : "#8C8C8C"
                        font.family: fLabel; font.pixelSize: 12
                    }
                    Text {
                        anchors.right: parent.right; anchors.rightMargin: 10; y: 4
                        text: usbMounted ? (Math.round(usbPct) + "%  " + usbFreeGb.toFixed(1) + "G") : "NO USB"
                        color: motorLogBox.usbCol
                        font.family: fNumber; font.pixelSize: 13
                    }
                    Rectangle {
                        x: 10; y: 26; width: parent.width - 20; height: 5; radius: 2
                        color: "#1E1E1E"
                        Rectangle {
                            visible: usbMounted
                            x: 0; y: 0; height: 5; radius: 2
                            width: Math.max(4, Math.round(parent.width * clampPct(usbPct) / 100.0))
                            color: motorLogBox.usbCol
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // FOOTER STRIP (x: 75..1845, y: 675..711)
    // =========================================================================
    Rectangle {
        x: 75; y: 675; width: 1770; height: 36
        radius: 6
        color: showResetToast ? "#0E2A1C" : "#121212"
        border.width: 1
        border.color: showResetToast ? "#22C55E" : "#323232"

        Row {
            visible: !showResetToast
            anchors.fill: parent
            anchors.leftMargin: 16; anchors.rightMargin: 16
            spacing: 0

            Text {
                width: 260; anchors.verticalCenter: parent.verticalCenter
                text: "ODO " + (odoValid ? (formatThousands(rawOdo) + " km") : "------")
                color: "#D4D4D4"; font.family: fLabel; font.pixelSize: 14; font.letterSpacing: 0.8
            }
            Item {
                width: 440; height: 34; anchors.verticalCenter: parent.verticalCenter
                Text {
                    visible: !(dtcHasErrors && maintHasAlert)
                    anchors.centerIn: parent
                    text: "BMW F10 535i \u2022 LOGGING v5.0.2 THOR"
                    color: "#B8B8B8"; font.family: fLabel; font.pixelSize: 14; font.letterSpacing: 0.8
                }
                Rectangle {
                    visible: dtcHasErrors && maintHasAlert
                    anchors.centerIn: parent
                    height: 24; width: svcMiniTxt.implicitWidth + 20; radius: 5
                    color: maintIsRed ? "#3B0D11" : "#2D1D06"
                    border.width: 1; border.color: maintIsRed ? "#EF4444" : "#F59E0B"
                    Text {
                        id: svcMiniTxt
                        anchors.centerIn: parent
                        text: maintEval ? ("SVC: " + maintEval.badgeText) : ""
                        color: maintIsRed ? "#FCA5A5" : "#FDE68A"
                        font.family: fLabel; font.pixelSize: 12; font.bold: true
                    }
                }
            }
            Text {
                width: 650; anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: dtcHasErrors
                    ? dtcFooterText
                    : (maintHasAlert && maintEval ? maintEval.footerText : "2\u00D7 BC: RESET \u2022 4\u00D7 DSC: ESCI \u2022 TIENI BC: MENU")
                color: dtcHasErrors
                    ? (dtcIsRed ? "#FF4D57" : "#FBBF24")
                    : (maintHasAlert ? (maintIsRed ? "#FF4D57" : "#FBBF24") : "#B8B8B8")
                font.family: fLabel; font.pixelSize: 13; font.bold: (dtcHasErrors || maintHasAlert); font.letterSpacing: 0.5
            }
            Text {
                width: 388; anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                text: csvActive && csvName.length > 0 ? ("CSV: " + csvName) : "USB: /bmw-logs/"
                color: csvActive ? "#FCA5A5" : "#8C8C8C"
                font.family: fLabel; font.pixelSize: 13; font.letterSpacing: 0.6
            }
        }

        Text {
            visible: showResetToast
            anchors.centerIn: parent
            text: "\u2713  PICCHI E HOLD AZZERATI"
            color: "#4ADE80"
            font.family: fLabel
            font.pixelSize: 15
            font.letterSpacing: 2
        }
    }
}
