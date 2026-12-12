// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)

import QtQuick 2.12
import "LoggingState.js" as LoggingState

// Drop-in replacement for qrc:/T507/menu/vehicles/MenuVehicleStyle*.qml
// Preserves all stock BMW styles and adds the new standalone "LOGGING" style.
Item {
    id: itemInfo
    width: 500
    height: 720

    // "default" = MenuVehicleStyle, "id7" = MenuVehicleStyleId7, "id8" = MenuVehicleStyleId8
    property string styleMode: "default"
    property int mIndex: 0
    property int mPressed: 0
    property int mCurrentIdx: 0
    property int activeRev: 0

    FontLoader { id: euroLoader; source: "file:///usr/share/fonts/EurostileLTW01-BoldEx2.ttf" }
    readonly property string fTitle: euroLoader.status === FontLoader.Ready ? euroLoader.name : "Eurostile"
    readonly property var g: (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.item) ? mGlobalId.item : null

    // Stock BMW style IDs + 97 = DAILY + 98 = SPORT + 99 = LOGGING + 100 = BACK
    readonly property var mEntries: {
        if (styleMode === "id7") {
            return [0, 1, 2, 99, 97, 98, 96, 100];
        }
        if (styleMode === "id8") {
            if (g && Number(g.mPowerDashboardEn) === 0)
                return [0, 1, 2, 3, 4, 5, 6, 7, 99, 97, 98, 96, 100];
            return [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 99, 97, 98, 96, 100];
        }
        return [0, 1, 2, 4, 7, 8, 9, 99, 97, 98, 96, 100];
    }

    function previewPath(styleId) {
        if (!g) return "";
        var prefix = g.mRccPrefix + "images/style/bmw/";
        switch (styleId) {
        case 0:  return prefix + "ui1.png";
        case 1:  return prefix + "ui2.png";
        case 2:  return prefix + "ui3.png";
        case 3:  return prefix + "ui5.png";
        case 4:  return prefix + "ui4.png";
        case 5:  return prefix + "ui5-2.png";
        case 6:  return prefix + "ui6.png";
        case 7:
            if (g.isBmwSport) return prefix + "6wb/sport.jpeg";
            if (g.isBmwEcoPro) return prefix + "6wb/eco.jpeg";
            return prefix + "6wb/comfort.jpeg";
        case 8:  return prefix + "ui8.png";
        case 9:  return prefix + "ui8_sport.png";
        case 96: return Qt.resolvedUrl("mhd.png");
        case 97: return Qt.resolvedUrl("daily.png");
        case 98: return Qt.resolvedUrl("sport.png");
        case 99: return prefix + "logging.png";
        default: return "";
        }
    }

    function isStyleActive(styleId) {
        var _rev = activeRev; // reactive dependency for checkmark updates
        if (!g) return false;
        if (styleId >= 96 && styleId <= 99) return LoggingState.isEnabled() && styleId === LoggingState.selectedStyle();
        if (LoggingState.isEnabled()) return false;
        var d = Number(g.dashboard);
        var sp = Number(g.sportMode);
        if (styleId === 8) return d === 8 && sp === 0;
        if (styleId === 9) return d === 8 && sp !== 0;
        return d === styleId;
    }

    function moveUp() {
        mCurrentIdx = (mCurrentIdx > 0) ? (mCurrentIdx - 1) : (mEntries.length - 1);
    }

    function moveDown() {
        mCurrentIdx = (mCurrentIdx + 1) % mEntries.length;
    }

    function applyCurrentEntry() {
        if (!g) return;
        var styleId = mEntries[mCurrentIdx];
        if (styleId === 100) {
            g.menuPageIndex = 0;
            return;
        }
        if (styleId >= 96 && styleId <= 99) {
            // Keep g.dashboard on its valid stock value (0..8) and enable LOGGING overlay!
            LoggingState.selectStyle(styleId);
            activeRev++;
            g.map = 0;
            // Close menu so the driver immediately sees the LOGGING dash
            g.menuPageIndex = 0;
            g.menuBarItemIndex = 0;
            g.menuBarIndex = 0;
            return;
        }
        // Stock BMW style selected -> disable LOGGING overlay cleanly
        LoggingState.setEnabled(false);
        activeRev++;
        if (styleId === 8) {
            g.sportMode = 0;
            g.dashboard = 8;
        } else if (styleId === 9) {
            g.sportMode = 1;
            g.dashboard = 8;
        } else {
            g.dashboard = styleId;
        }
        g.map = 0;
    }

    // -------------------------------------------------------------------------
    // Native ItemInfo-compatible key dispatcher (matches ItemInfo.qml 0xb5c290)
    // -------------------------------------------------------------------------
    function key(keycode, state) {
        if (!g) return;
        switch (keycode) {
        case g.swcHome:      key_home(state); break;
        case g.swcBack:      key_back(state); break;
        case g.swcUp:        key_up(state); break;
        case g.swcDown:      key_down(state); break;
        case g.swcLeft:      key_left(state); break;
        case g.swcRight:     key_right(state); break;
        case g.swcSingleUp:  key_back(state); break;
        case g.swcSingleDn:  key_modes(state); break;
        case g.swcModes:     key_modes(state); break;
        case g.swcEnter:     key_enter(state); break;
        }
    }

    function key_home(state) {
        if (state === 0 && g) {
            g.menuPageIndex = 0;
            g.menuBarItemIndex = 0;
            g.menuBarIndex = 0;
        }
    }

    function key_back(state) {
        if (state === 1) {
            mPressed = 1;
        } else if (state === 0 || state === 2) {
            mPressed = 0;
            if (g) g.menuPageIndex = 0;
        }
    }

    function key_up(state) {
        if (state === 1) {
            moveUp();
        }
    }

    function key_down(state) {
        if (state === 1) {
            moveDown();
        }
    }

    function key_left(state) {
        key_up(state);
    }

    function key_right(state) {
        key_down(state);
    }

    function key_enter(state) {
        if (state === 1) {
            mPressed = 1;
        } else if (state === 0 && mPressed) {
            mPressed = 0;
            applyCurrentEntry();
        } else if (state === 2) {
            mPressed = 0;
            applyCurrentEntry();
        }
    }

    // Single-button BMW BC stalk navigation:
    // Short press = move down; Long press (state === 2) = confirm/select!
    function key_modes(state) {
        if (state === 1) {
            mPressed = 1;
        } else if (state === 2) {
            mPressed = 0;
            applyCurrentEntry();
        } else if (state === 0) {
            if (mPressed) {
                mPressed = 0;
                moveDown();
            }
        }
    }

    Component.onCompleted: {
        // Highlight currently active style on open
        for (var i = 0; i < mEntries.length; i++) {
            if (isStyleActive(mEntries[i])) {
                mCurrentIdx = i;
                break;
            }
        }
    }

    // -------------------------------------------------------------------------
    // Visual Layout (matches native 500x720 menu column geometry)
    // -------------------------------------------------------------------------
    Text {
        anchors.top: parent.top
        anchors.topMargin: 168
        anchors.horizontalCenter: parent.horizontalCenter
        text: (typeof mTranslationId !== "undefined" && mTranslationId && mTranslationId.item && mTranslationId.item.mStyle)
              ? mTranslationId.item.mStyle : "STILE"
        color: "#F8FAFC"
        font.family: fTitle
        font.pixelSize: 26
        font.letterSpacing: 1.5
    }

    ListView {
        id: styleListView
        x: 85
        y: 222
        width: 330
        height: 316
        clip: true
        spacing: 12
        interactive: false
        currentIndex: mCurrentIdx
        preferredHighlightBegin: 88
        preferredHighlightEnd: 220
        highlightRangeMode: ListView.ApplyRange
        highlightMoveDuration: 180
        model: mEntries

        delegate: Item {
            width: 330
            height: (modelData === 100) ? 58 : 124
            property bool isFocused: (index === mCurrentIdx)
            property bool isActive: isStyleActive(modelData)

            // Style thumbnail card
            Rectangle {
                visible: modelData !== 100
                anchors.fill: parent
                radius: 8
                color: isFocused ? "#122134" : "#0C111B"
                border.width: isFocused ? 2 : 1
                border.color: isFocused ? (modelData === 99 ? "#00D4FF" : "#F59E0B") : "#1F2D40"

                Image {
                    anchors.centerIn: parent
                    width: 300
                    height: modelData >= 96 ? 88 : 112
                    anchors.verticalCenterOffset: modelData >= 96 ? -9 : 0
                    fillMode: Image.PreserveAspectFit
                    source: previewPath(modelData)
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 3
                    visible: modelData >= 96 && modelData <= 99
                    text: modelData === 96 ? "MHD+" : modelData === 97 ? "DAILY" : modelData === 98 ? "SPORT" : "LOGGING"
                    color: modelData === 98 ? "#FFAD42" : "#51DCFF"
                    font.family: fTitle; font.pixelSize: 14
                }

                // Active checkmark badge
                Rectangle {
                    visible: isActive
                    width: 24; height: 24; radius: 12
                    anchors.top: parent.top; anchors.right: parent.right
                    anchors.topMargin: 8; anchors.rightMargin: 10
                    color: (modelData === 99) ? "#00D4FF" : "#22C55E"
                    Text {
                        anchors.centerIn: parent
                        text: "\u2713"
                        color: "#05070B"
                        font.pixelSize: 15
                        font.bold: true
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        mCurrentIdx = index;
                        applyCurrentEntry();
                    }
                }
            }

            // Back button card (modelData === 100)
            Rectangle {
                visible: modelData === 100
                anchors.fill: parent
                radius: 8
                color: isFocused ? "#1B283C" : "#101622"
                border.width: isFocused ? 2 : 1
                border.color: isFocused ? "#00D4FF" : "#233044"

                Text {
                    anchors.centerIn: parent
                    text: (typeof mTranslationId !== "undefined" && mTranslationId && mTranslationId.item && mTranslationId.item.mBack)
                          ? mTranslationId.item.mBack : "INDIETRO"
                    color: isFocused ? "#FFFFFF" : "#94A3B8"
                    font.family: fTitle
                    font.pixelSize: 20
                    font.letterSpacing: 1.5
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        mCurrentIdx = index;
                        applyCurrentEntry();
                    }
                }
            }
        }
    }

    // Compact scrollbar indicator on the right (matching MenuListProgressbar position)
    Rectangle {
        anchors.right: parent.right
        anchors.rightMargin: 64
        anchors.top: parent.top
        anchors.topMargin: 226
        width: 4
        height: 306
        radius: 2
        color: "#1B2534"

        Rectangle {
            width: 4
            radius: 2
            color: "#00D4FF"
            height: Math.max(28, 306 / Math.max(1, mEntries.length))
            y: (306 - height) * (mCurrentIdx / Math.max(1, mEntries.length - 1))
        }
    }

    // Subtle hint at bottom of menu panel
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: styleListView.bottom
        anchors.topMargin: 16
        text: (mCurrentIdx + 1) + " / " + mEntries.length
        color: "#64748B"
        font.family: fTitle
        font.pixelSize: 14
    }
}
