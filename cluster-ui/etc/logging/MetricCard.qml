import QtQuick 2.12

Item {
    id: card

    property string labelText: ""
    property string valueText: "--"
    property string unitText: ""
    property string peakLabel: ""
    property string peakValue: "--"
    property string peakValueColor: "#F5F5F5"
    property string accentColor: "#00D4FF"
    property string valueColor: "#FFFFFF"
    property int valuePixelSize: 40
    property string valueFont: ""
    property bool forceValueVisible: false
    property bool alertState: false
    property bool alertFlash: true
    property real fillPercent: 0          // 0..100
    property bool validData: false
    property var scaleLabels: ["0", "50", "100"]
    property var zones: [
        { limit: 100, color: "#00D4FF" }
    ]
    property string fontLabel: "Eurostile"
    property string fontNumber: "Pirulen"
    property string fontBody: "Roboto"

    function segmentColor(segPct) {
        for (var i = 0; i < zones.length; i++) {
            if (segPct <= zones[i].limit)
                return zones[i].color;
        }
        return zones.length > 0 ? zones[zones.length - 1].color : accentColor;
    }

    function dimSegmentColor(segPct) {
        return "#181818";
    }

    Rectangle {
        anchors.fill: parent
        radius: 8
        border.width: card.alertState ? 2 : 1
        border.color: card.alertState ? (card.alertFlash ? "#FF2A36" : "#991B1B") : "#363636"
        gradient: Gradient {
            GradientStop { position: 0.0; color: card.alertState ? "#420B10" : "#161616" }
            GradientStop { position: 1.0; color: card.alertState ? "#200608" : "#0D0D0D" }
        }

        // Left colored motorsport accent bar
        Rectangle {
            width: 4
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.topMargin: 2
            anchors.bottomMargin: 2
            radius: 2
            color: card.alertState ? "#FF2A36" : card.accentColor
        }

        // Header row: label + peak pill + big value + unit
        Item {
            id: topRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 18
            anchors.rightMargin: 16
            anchors.topMargin: 8
            height: 48

            Text {
                id: lblItem
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: card.labelText
                color: card.alertState ? "#FCA5A5" : "#B8B8B8"
                font.family: card.fontLabel
                font.pixelSize: 18
                font.letterSpacing: 1.0
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 9

                Rectangle {
                    visible: card.peakLabel.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    height: 26
                    width: peakRow.implicitWidth + 16
                    radius: 4
                    color: card.alertState ? "#280709" : "#0A0A0A"
                    border.width: 1
                    border.color: card.alertState ? "#7F1D1D" : "#343434"

                    Row {
                        id: peakRow
                        anchors.centerIn: parent
                        spacing: 5
                        Text {
                            text: card.peakLabel
                            color: card.alertState ? "#FCA5A5" : "#B8B8B8"
                            font.family: card.fontBody
                            font.pixelSize: 14
                        }
                        Text {
                            text: card.peakValue
                            color: card.peakValueColor
                            font.family: card.fontBody
                            font.bold: true
                            font.pixelSize: 14
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: card.valueText
                    color: (card.validData || card.forceValueVisible) ? card.valueColor : "#6B6B6B"
                    font.family: card.valueFont.length > 0 ? card.valueFont : card.fontNumber
                    font.pixelSize: card.valuePixelSize
                }

                Text {
                    id: unitItem
                    visible: card.unitText.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: 7
                    text: card.unitText
                    color: card.alertState ? "#FCA5A5" : "#8C8C8C"
                    font.family: card.fontLabel
                    font.pixelSize: 16
                }
            }
        }

        // 24-segment crisp horizontal scale bar (v3: lit = current state color, unlit = dim zone hint)
        Item {
            id: barRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: topRow.bottom
            anchors.leftMargin: 18
            anchors.rightMargin: 16
            anchors.topMargin: 5
            height: 22

            Row {
                anchors.fill: parent
                spacing: 4

                Repeater {
                    model: 24
                    Rectangle {
                        property real segPct: ((index + 1) / 24.0) * 100.0
                        property bool isOn: card.validData && (segPct <= Math.max(0, Math.min(100, card.fillPercent)))
                        width: (barRow.width - 23 * 4) / 24
                        height: 18
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 2
                        color: isOn ? (card.alertState ? "#EF4444" : card.accentColor) : card.dimSegmentColor(segPct)
                    }
                }
            }
        }

        // Scale labels along bottom
        Item {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 18
            anchors.rightMargin: 16
            anchors.bottomMargin: 7
            height: 17

            Repeater {
                model: card.scaleLabels.length
                Text {
                    property int count: card.scaleLabels.length
                    text: card.scaleLabels[index]
                    color: card.alertState ? "#FCA5A5" : "#787878"
                    font.family: card.fontLabel
                    font.pixelSize: 13
                    y: 0
                    x: {
                        if (count <= 1) return 0;
                        if (index === 0) return 0;
                        if (index === count - 1) return parent.width - implicitWidth;
                        return (parent.width * index / (count - 1)) - (implicitWidth / 2);
                    }
                }
            }
        }
    }
}
