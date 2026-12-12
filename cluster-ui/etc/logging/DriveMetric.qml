// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick 2.12

Item {
    id: tile
    property string label
    property string value
    property string unit
    property real fraction
    property color accent
    property string labelFace
    property string numberFace
    height: 134
    Text {
        y: 8; text: tile.label; color: "#AEBBC7"
        font.family: tile.labelFace; font.pixelSize: 20; font.letterSpacing: 2
    }
    Text {
        y: 36; width: parent.width - 99; height: 76
        verticalAlignment: Text.AlignVCenter
        text: tile.value; color: "#F5FAFF"
        font.family: tile.numberFace; font.pixelSize: 54
        fontSizeMode: Text.Fit; minimumPixelSize: 24
    }
    Text {
        anchors.right: parent.right; y: 61
        text: tile.unit; color: tile.accent
        font.family: tile.labelFace; font.pixelSize: 24
    }
    Row {
        y: 115; spacing: 4
        Repeater {
            model: 28
            Rectangle {
                height: 9; width: (tile.width - 108) / 28
                color: index < Math.round(28 * tile.fraction) ? tile.accent : "#202933"
            }
        }
    }
}
