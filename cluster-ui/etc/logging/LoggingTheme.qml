// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
import QtQuick 2.12

// Created by TelemetryDashboard. Inherits its live bindings via QML context.
Item {
    anchors.fill: parent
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
                            objectName: "heroAlertLabel"
                            width: 292; height: 32
                            fontSizeMode: Text.Fit; minimumPixelSize: 10
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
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
                        width: parent.width - 14; height: parent.height - 4
                        fontSizeMode: Text.Fit; minimumPixelSize: 10; elide: Text.ElideRight
                        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                        text: openDoorsText
                        color: "#FEF2F2"; font.family: fLabel; font.pixelSize: 12
                    }
                }

                Text {
                    visible: !heroAlertActive && !shiftFlashActive && openDoorsText.length === 0
                    anchors.right: parent.right; anchors.top: parent.top; anchors.topMargin: 12
                    text: cruiseText || "SPEED"
                    color: cruiseText ? "#56E8B1" : "#8C8C8C"; font.family: fLabel; font.pixelSize: 17; font.letterSpacing: 2.5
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
            property bool afrLeanRed: leanUnderBoost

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
                    color: "#0A0A0A"; border.width: 1; border.color: highIat ? "#7F1D1D" : "#343434"
                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        text: "IAT AIR"; color: "#8C8C8C"; font.family: fLabel; font.pixelSize: 14
                    }
                    Text {
                        anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        text: dmeLive ? (Math.round(obdIatC) + " \u00B0C") : "--"
                        color: !dmeLive ? "#6B6B6B" : (highIat ? "#FF4D57" : (obdIatC >= 50 ? "#F59E0B" : (obdIatC < 35 ? "#38BDF8" : "#4ADE80")))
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
}
