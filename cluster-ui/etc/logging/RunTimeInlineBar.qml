import QtQuick 2.12

// Zero-Canvas, pure GPU Rectangle 4-segment indicator placed cleanly between the icon
// and right-aligned numeric readout inside stock RunTimeInfoItem (width 320, height 50).
// Spans x: 80..168 (leaves clean gap on both sides of icon and "12.2 v" / "104 °C").
Item {
    id: inlineBar
    width: 88
    height: 14

    property bool isLoggingInlineBar: true
    property int itemIndex: -1   // 0=Battery, 1=OilTemp, 2=OilPress, 4=WaterTemp

    readonly property var g: (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.item) ? mGlobalId.item : null

    // Discrete number of lit bars (0..4) — clean full segments, never ugly half-slivers
    readonly property int litCount: {
        if (!g) return 0;
        if (itemIndex === 0) {
            var bv = Number(g.batterVoltage);
            if (bv === 0xFF || bv === 0xFE || bv < 6 || bv > 19.9) return 0;
            if (bv < 11.9) return 1;
            if (bv < 12.6) return 2;
            if (bv < 13.8) return 3;
            return 4;
        }
        if (itemIndex === 1) {
            var ot = Number(g.oilTemp);
            if (ot !== 0xFF && ot !== 0xFE && ot !== 0xFC && ot >= -40 && ot <= 200) {
                if (ot < 55)  return 1;
                if (ot < 90)  return 2;
                if (ot < 120) return 3;
                return 4;
            }
            var op = Number(g.oilTempPercentage);
            if (op !== 0xFF && op >= 0 && op <= 100) return Math.max(1, Math.min(4, Math.ceil(op / 25.0)));
            return 0;
        }
        if (itemIndex === 2) {
            var opr = Number(g.oilPressurePercentage);
            if (opr !== 0xFF && opr >= 0 && opr <= 100) return Math.max(1, Math.min(4, Math.ceil(opr / 25.0)));
            return 0;
        }
        if (itemIndex === 4) {
            var wt = Number(g.waterTemp);
            if (wt !== 0xFF && wt !== 0xFE && wt !== 0xFC && wt >= -40 && wt <= 160) {
                if (wt < 50)  return 1;
                if (wt < 80)  return 2;
                if (wt < 107) return 3;
                return 4;
            }
            var wp = Number(g.waterTempPercentage);
            if (wp !== 0xFF && wp >= 0 && wp <= 100) return Math.max(1, Math.min(4, Math.ceil(wp / 25.0)));
            return 0;
        }
        return 0;
    }

    // Dynamic thermal color: blue when cold, green when warm/optimal, amber when hot, red when overheating
    readonly property string barColor: {
        if (!g) return "#E5E7EB";
        if (itemIndex === 0) {
            var bv = Number(g.batterVoltage);
            if (bv !== 0xFF && (bv < 11.9 || bv > 15.2)) return "#FF2A36";
            return "#E5E7EB";
        }
        if (itemIndex === 1) {
            var ot = Number(g.oilTemp);
            if (ot !== 0xFF && ot !== 0xFE && ot !== 0xFC && ot >= -40 && ot <= 200) {
                if (ot >= 130) return "#FF2A36";   // overtemp red
                if (ot >= 120) return "#FF9E0B";   // hot amber
                if (ot >= 90)  return "#22C55E";   // warm/optimal green
                return "#00C8FF";                  // cold blue
            }
            return "#00C8FF";
        }
        if (itemIndex === 2) {
            var opr = Number(g.oilPressurePercentage);
            if (opr < 20) return "#FF2A36";
            if (opr < 35) return "#FF9E0B";
            return "#22C55E";
        }
        if (itemIndex === 4) {
            var wt = Number(g.waterTemp);
            if (wt !== 0xFF && wt !== 0xFE && wt !== 0xFC && wt >= -40 && wt <= 160) {
                if (wt >= 113) return "#FF2A36";   // overtemp red
                if (wt >= 107) return "#FF9E0B";   // hot amber
                if (wt >= 80)  return "#22C55E";   // warm/optimal green (N55 MHD Sport)
                return "#00C8FF";                  // cold blue
            }
            return "#00C8FF";
        }
        return "#E5E7EB";
    }

    Row {
        anchors.verticalCenter: parent.verticalCenter
        spacing: 4

        Repeater {
            model: 4
            Rectangle {
                width: 19
                height: 11
                radius: 2
                color: (index < inlineBar.litCount) ? inlineBar.barColor : "#232A34"
                border.width: 1
                border.color: (index < inlineBar.litCount) ? "#44FFFFFF" : "#384250"

                // Subtle top specular strip on lit segments
                Rectangle {
                    visible: index < inlineBar.litCount
                    x: 1; y: 1
                    width: parent.width - 2
                    height: 3
                    radius: 1
                    color: "#44FFFFFF"
                }
            }
        }
    }
}
