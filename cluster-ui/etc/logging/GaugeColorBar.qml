import QtQuick 2.12

// Dynamic thermal-colored 4-segment skewed progress bar overlay for stock
// OilTempGauge & CoolantGauge inside m3/common/RunTimeInfo.qml (#1 ui1 & other BMW styles).
// Blue when cold, green when at operating temp, amber when hot, red when overheating.
Canvas {
    id: colorBar
    anchors.fill: parent

    property bool isLoggingBarOverlay: true
    property var gaugeItem: null
    property string gaugeKind: ""   // "oil" or "water"
    property int totalBars: 4
    property real barWidth: 70
    property real barHeight: 20
    property real spacing: 6
    property real skewX: 10

    readonly property var g: (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.item) ? mGlobalId.item : null

    readonly property string barColor: {
        if (!g) return "#00C8FF";
        if (gaugeKind === "oil") {
            var ot = Number(g.oilTemp);
            if (ot !== 0xFF && ot !== 0xFE && ot !== 0xFC && ot >= -40 && ot <= 200) {
                if (ot >= 130) return "#FF2A36";   // overheat red
                if (ot >= 120) return "#FF9E0B";   // hot amber
                if (ot >= 90)  return "#22C55E";   // warm/optimal green
                return "#00C8FF";                  // cold blue
            }
            var op = Number(g.oilTempPercentage);
            if (op >= 87) return "#FF2A36";
            if (op >= 76) return "#FF9E0B";
            if (op >= 58) return "#22C55E";
            return "#00C8FF";
        }
        if (gaugeKind === "water") {
            var wt = Number(g.waterTemp);
            if (wt !== 0xFF && wt !== 0xFE && wt !== 0xFC && wt >= -40 && wt <= 160) {
                if (wt >= 113) return "#FF2A36";   // overheat red
                if (wt >= 107) return "#FF9E0B";   // hot amber
                if (wt >= 80)  return "#22C55E";   // warm/optimal green (N55 MHD Sport)
                return "#00C8FF";                  // cold blue
            }
            var wp = Number(g.waterTempPercentage);
            if (wp >= 87) return "#FF2A36";
            if (wp >= 76) return "#FF9E0B";
            if (wp >= 70) return "#22C55E";
            return "#00C8FF";
        }
        return "#FFFFFF";
    }

    onBarColorChanged: requestPaint()
    onVisibleChanged: if (visible) requestPaint()

    Connections {
        target: gaugeItem
        onMLevelChanged: colorBar.requestPaint()
    }

    Component.onCompleted: requestPaint()

    onPaint: {
        var ctx = getContext("2d");
        ctx.reset();
        if (!gaugeItem) return;
        var lvl = Number(gaugeItem.mLevel) || 0;
        if (lvl <= 0.5) return;

        ctx.save();
        // Clip to the exact animated progress trapezoid matching stock mMaskId
        ctx.beginPath();
        ctx.moveTo(skewX, 0);
        ctx.lineTo(lvl + skewX, 0);
        ctx.lineTo(lvl, barHeight);
        ctx.lineTo(0, barHeight);
        ctx.closePath();
        ctx.clip();

        // Draw the 4 skewed segments in the live thermal color
        ctx.fillStyle = barColor;
        ctx.strokeStyle = "#333333";
        ctx.lineWidth = 1;
        for (var i = 0; i < totalBars; i++) {
            var bx = i * (barWidth + spacing);
            ctx.beginPath();
            ctx.moveTo(bx + skewX, 0);
            ctx.lineTo(bx + barWidth + skewX, 0);
            ctx.lineTo(bx + barWidth, barHeight);
            ctx.lineTo(bx, barHeight);
            ctx.closePath();
            ctx.fill();
            ctx.stroke();
        }
        ctx.restore();
    }
}
