import QtQuick 2.12

// Numeric readout attached beside each 500x50 bar inside stock m3/common/RunTimeInfo.qml
// (used on #1 ui1 and other BMW styles when cycling BC to Oil / Coolant / Battery bars).
Item {
    id: readout
    width: 116
    height: 44

    // Marker property to avoid attaching twice to the same gauge
    property bool isLoggingNumericOverlay: true
    // "oil", "water", "battery", "oilpres"
    property string gaugeKind: ""

    FontLoader { id: numFontLoader;  source: "file:///usr/share/fonts/pirulen.ttf" }
    FontLoader { id: unitFontLoader; source: "file:///usr/share/fonts/EurostileLTW01-BoldEx2.ttf" }

    readonly property string fNum:  numFontLoader.status === FontLoader.Ready  ? numFontLoader.name  : "Pirulen"
    readonly property string fUnit: unitFontLoader.status === FontLoader.Ready ? unitFontLoader.name : "Eurostile"
    readonly property var g: (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.item) ? mGlobalId.item : null

    readonly property bool useCelsius: !g || Number(g.temperatureUnit) !== 0
    readonly property string tempUnitStr: useCelsius ? "\u00B0C" : "\u00B0F"

    // Live formatted number
    readonly property string valueText: {
        if (!g) return "--";
        if (gaugeKind === "oil") {
            var ot = Number(g.oilTemp);
            if (ot === 0xFF || ot === 0xFE || ot === 0xFC || ot < -40 || ot > 200) return "--";
            return String(useCelsius ? Math.round(ot) : Math.round(ot * 1.8 + 32));
        }
        if (gaugeKind === "water") {
            var wt = Number(g.waterTemp);
            if (wt === 0xFF || wt === 0xFE || wt === 0xFC || wt < -40 || wt > 160) return "--";
            return String(useCelsius ? Math.round(wt) : Math.round(wt * 1.8 + 32));
        }
        if (gaugeKind === "battery") {
            var bv = Number(g.batterVoltage);
            if (bv === 0xFF || bv === 0xFE || bv < 6.0 || bv > 19.9) return "--.-";
            return bv.toFixed(1);
        }
        if (gaugeKind === "oilpres") {
            var op = Number(g.oilPressurePercentage);
            if (op === 0xFF || op <= 0 || op > 100) return "--";
            return String(op);
        }
        return "";
    }

    readonly property string unitText: {
        if (gaugeKind === "oil" || gaugeKind === "water") return tempUnitStr;
        if (gaugeKind === "battery") return "V";
        if (gaugeKind === "oilpres") return valueText === "--" ? "" : "%";
        return "";
    }

    readonly property string valueColor: {
        if (!g || valueText === "--" || valueText === "--.-") return "#94A3B8";
        if (gaugeKind === "oil") {
            var ot = Number(g.oilTemp);
            if (ot >= 130) return "#FF2A36";
            if (ot >= 120) return "#FF9E0B";
            if (ot >= 90)  return "#22C55E";
            return "#00C8FF";
        }
        if (gaugeKind === "water") {
            var wt = Number(g.waterTemp);
            if (wt >= 113) return "#FF2A36";
            if (wt >= 107) return "#FF9E0B";
            if (wt >= 80)  return "#22C55E";
            return "#00C8FF";
        }
        if (gaugeKind === "battery") {
            var bv = Number(g.batterVoltage);
            if (bv < 11.9 || bv > 15.2) return "#FF2A36";
            if (bv < 12.4) return "#FF9E0B";
            return "#FFFFFF";
        }
        if (gaugeKind === "oilpres") {
            var op = Number(g.oilPressurePercentage);
            if (op < 20) return "#FF2A36";
            return "#FFFFFF";
        }
        return "#FFFFFF";
    }

    Row {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: -1
        spacing: 2

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: readout.valueText
            color: readout.valueColor
            font.family: readout.fNum
            font.pixelSize: 21
            style: Text.Outline
            styleColor: "#CC000000"
        }

        Text {
            visible: readout.unitText.length > 0
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 2
            text: readout.unitText
            color: "#CBD5E1"
            font.family: readout.fUnit
            font.pixelSize: 14
            style: Text.Outline
            styleColor: "#CC000000"
        }
    }
}
