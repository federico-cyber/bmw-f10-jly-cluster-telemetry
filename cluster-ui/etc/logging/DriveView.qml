// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick 2.12

Item {
    id: view
    property var dash
    property string title: sport ? "SPORT" : "DAILY"
    property bool guide: false
    property bool sport: false
    property color accent: sport ? "#FFAD42" : "#51DCFF"
    width: 1920; height: 500

    // Inset the upper instruments to clear the hood on the F10.
    Repeater {
        model: 6
        DriveMetric {
            visible: !view.guide || index < 3
            property int line: index % 3
            width: 434; x: index < 3 ? 153 - line * 26 : 1333 + line * 26
            y: 19 + line * 158
            labelFace: dash.fLabel; numberFace: dash.fNumber
            label: ["OLIO MOTORE", "LIQUIDO", "CAMBIO 8HP",
                    view.sport ? "TURBO" : "AUTONOMIA",
                    view.sport ? "PRESSIONE OLIO" : "CARBURANTE",
                    view.sport ? "CARBURANTE" : "BATTERIA"][index]
            unit: index < 3 ? "°C" : (index === 3 ? (view.sport ? "bar" : "km")
                : (index === 4 ? (view.sport ? "bar" : "%") : (view.sport ? "%" : "V")))
            value: {
                if (index === 0) return dash.oilTempValid ? Math.round(dash.rawOilTemp) : "--";
                if (index === 1) return dash.waterTempValid ? Math.round(dash.rawWaterTemp) : "--";
                if (index === 2) return dash.atfTempValid ? Math.round(dash.rawAtfTemp) : "--";
                if (index === 3) return view.sport ? (dash.dmeLive ? dash.obdBoostBar.toFixed(2) : "--")
                                                   : (dash.dteValid ? dash.rawDte : "--");
                if (index === 4 && view.sport) return dash.dmeLive ? dash.obdOilPressBar.toFixed(2) : "--";
                if (index === 5 && !view.sport) return dash.battValid ? dash.rawBatt.toFixed(1) : "--";
                return dash.fuelValid ? dash.rawFuelPct : "--";
            }
            accent: value === "--" ? "#89939C"
                : label === "BATTERIA" && (dash.battIsAmber || dash.battSocAmb || dash.battSohAmb) ? "#FFAD42"
                : label === "CARBURANTE" && dash.rawFuelPct <= 25 ? (dash.rawFuelPct <= 15 ? "#FF4D57" : "#FFAD42")
                : (index === 0 && !dash.oilWarm || index === 1 && !dash.watWarm || index === 2 && !dash.atfWarm)
                  ? "#51DCFF" : (index < 3 ? "#43E6B3" : view.accent)
            fraction: {
                if (value === "--") return 0;
                if (index === 0) return dash.oilTempPct / 100;
                if (index === 1) return dash.waterTempPct / 100;
                if (index === 2) return dash.atfTempPct / 100;
                if (index === 3) return view.sport ? dash.obdBoostBar / dash.boostMaxBar : dash.rawDte / 1000;
                if (index === 4 && view.sport) return dash.obdOilPressBar / dash.oilPressMaxBar;
                if (index === 5 && !view.sport) return (dash.rawBatt - 10) / 6;
                return dash.rawFuelPct / 100;
            }
        }
    }

    Rectangle {
        x: 623; y: 28; width: 674; height: 444; radius: 16
        gradient: Gradient {
            GradientStop { position: 0; color: view.sport ? "#25180B" : "#091D2B" }
            GradientStop { position: 1; color: "#030609" }
        }
        border.color: view.sport ? "#764921" : "#174564"
        Text {
            anchors.horizontalCenter: parent.horizontalCenter; y: 27
            text: view.title
            font.family: dash.fLabel; font.pixelSize: 23; font.letterSpacing: 7; color: view.accent
        }
        Text {
            y: 53; width: 618; x: 28; height: 210; text: dash.liveSpeed
            font.family: dash.fNumber; font.pixelSize: 178; color: "#FFFFFF"
            fontSizeMode: Text.Fit; minimumPixelSize: 90
            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter; y: 253
            text: "km/h"; font.family: dash.fLabel; font.pixelSize: 24; color: "#AEBBC7"
        }
        Rectangle { x: 47; y: 307; width: 580; height: 2; color: view.accent; opacity: 0.55 }
        Text {
            x: 34; y: 311; width: 248; height: 120
            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
            text: dash.liveGear; font.family: dash.fNumber; font.pixelSize: 72
            fontSizeMode: Text.Fit; minimumPixelSize: 26; color: view.accent
        }
        Text {
            x: 285; width: 340; y: 313; height: 114
            horizontalAlignment: Text.AlignRight; verticalAlignment: Text.AlignVCenter
            text: dash.cruiseText || (view.sport ? dash.liveRpm + " rpm" : dash.driveModeStr)
            font.family: dash.fLabel; font.pixelSize: 32; color: dash.cruiseText ? "#56E8B1" : "#EDF4FF"
            fontSizeMode: Text.Fit; minimumPixelSize: 16
        }
    }
}
