// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick 2.12

// Passive companion. Selection and confirmation belong to MHD+, never to the cluster.
Item {
    property var dash
    width: 1920; height: 500
    DailyTheme { dash: parent.dash; title: "MHD+"; guide: dash.parked }
    Rectangle {
        visible: dash.parked
        x: 1310; y: 27; width: 476; height: 447
        color: "#0A101A"; border.color: "#315376"; radius: 14
        Column {
            x: 24; y: 25; spacing: 16
            Repeater {
                model: ["MHD+   /   MULTIMAP", "SET/LIM   ·   2 s", "Apri il menu MHD+",
                        "PAGINA 1   ·   SU / GIÙ", "Un lampeggio. Scegli con il cruise.",
                        "SET/LIM   ·   2 s", "Conferma e chiudi il menu",
                        "Slot non letto dal quadro"]
                Text {
                    width: 428; height: 34
                    text: modelData; color: index === 0 ? "#51DCFF" : (index === 7 ? "#FFAD42" : (index % 2 ? "#FFFFFF" : "#B9C9DB"))
                    font.family: index === 0 || index % 2 ? dash.fLabel : dash.fBody
                    font.pixelSize: index === 0 ? 24 : 25
                    fontSizeMode: Text.Fit; minimumPixelSize: 16
                }
            }
        }
    }
}
