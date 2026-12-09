import QtQuick 2.12
import "MaintenanceState.js" as MaintState

// Multi-UI Check-Control banner (9s on ignition) + persistent discrete Service pill on stock BMW UIs.
// Attached directly to dashboardRoot (z: 515) by LoggingBootstrap.qml.
// Completely invisible when no enabled item is imminent (amber) or overdue (red).
Item {
    id: overlayRoot
    width: 1920
    height: 720
    z: 515

    property bool loggingActive: false
    property var evalSnap: null

    readonly property var g: (typeof mGlobalId !== "undefined" && mGlobalId && mGlobalId.item) ? mGlobalId.item : null

    FontLoader { id: euroLoader; source: "file:///usr/share/fonts/EurostileLTW01-BoldEx2.ttf" }
    FontLoader { id: robotoLoader; source: "file:///usr/share/fonts/Roboto-Regular.ttf" }
    readonly property string fTitle: euroLoader.status === FontLoader.Ready ? euroLoader.name : "Eurostile"
    readonly property string fBody: robotoLoader.status === FontLoader.Ready ? robotoLoader.name : "Roboto"

    readonly property bool uiContextAllowed: g !== null
        && Number(g.splashEnd) !== 0
        && Number(g.acc) !== 0
        && Number(g.camera) === 0
        && Number(g.map) === 0
        && Number(g.radarEnabled) === 0
        && Number(g.menuBarIndex) === 0

    readonly property bool hasAlert: evalSnap !== null && evalSnap.hasAlert === true
    readonly property bool isRed: evalSnap !== null && evalSnap.isRed === true

    visible: hasAlert && uiContextAllowed

    // Startup banner state (re-arms on acc===0 or splashEnd===0, or when dueCount increases)
    property bool bannerShownThisCycle: false
    property bool bannerVisible: false
    property int lastShownDueCount: 0
    property real bannerProgress: 1.0
    property double bannerStartedMs: 0
    readonly property int bannerDurationMs: 9000
    property bool pulseOn: true

    function checkTriggerBanner() {
        if (!g) return;
        var ignOn = Number(g.splashEnd) !== 0 && Number(g.acc) !== 0;
        if (!ignOn) {
            bannerShownThisCycle = false;
            bannerVisible = false;
            lastShownDueCount = 0;
            bannerDelayTimer.stop();
            bannerTickTimer.stop();
            return;
        }
        if (!hasAlert) {
            bannerVisible = false;
            bannerDelayTimer.stop();
            bannerTickTimer.stop();
            return;
        }
        var curDue = evalSnap ? Number(evalSnap.dueCount || 0) : 0;
        if (!bannerShownThisCycle) {
            if (!bannerDelayTimer.running && !bannerVisible) {
                bannerDelayTimer.restart();
            }
        } else if (curDue > lastShownDueCount) {
            // Escalate immediately if a new item just became overdue while driving
            showBannerNow();
        }
    }

    function showBannerNow() {
        if (!hasAlert || !g || Number(g.splashEnd) === 0 || Number(g.acc) === 0) return;
        bannerShownThisCycle = true;
        lastShownDueCount = evalSnap ? Number(evalSnap.dueCount || 0) : 0;
        bannerProgress = 1.0;
        bannerStartedMs = Date.now();
        bannerVisible = true;
        bannerTickTimer.restart();
    }

    function onIgnitionStateChanged() {
        checkTriggerBanner();
    }

    onEvalSnapChanged: {
        checkTriggerBanner();
    }

    Timer {
        id: bannerDelayTimer
        interval: 1500
        repeat: false
        onTriggered: showBannerNow()
    }

    // Runs ONLY for the 9s window while the startup banner is visible (zero idle timers!)
    Timer {
        id: bannerTickTimer
        interval: 100
        repeat: true
        running: bannerVisible
        onTriggered: {
            var elapsed = Date.now() - bannerStartedMs;
            if (elapsed >= bannerDurationMs) {
                bannerVisible = false;
                bannerProgress = 0.0;
                stop();
            } else {
                bannerProgress = Math.max(0.0, 1.0 - (elapsed / bannerDurationMs));
            }
        }
    }

    // Runs ONLY while stock pill is visible and at least one item is overdue (red)
    Timer {
        id: redPulseTimer
        interval: 600
        repeat: true
        running: overlayRoot.visible && !loggingActive && !bannerVisible && isRed
        onTriggered: pulseOn = !pulseOn
    }

    Component.onCompleted: checkTriggerBanner()

    // =========================================================================
    // 1) STARTUP CHECK-CONTROL BANNER (8-10s, centered, visible on ALL UIs)
    // =========================================================================
    Rectangle {
        id: startupBanner
        visible: bannerVisible && hasAlert
        anchors.horizontalCenter: parent.horizontalCenter
        y: 118
        width: 680
        height: bannerCol.implicitHeight + 30
        radius: 10
        color: "#EB0A0E17"
        border.width: 2
        border.color: isRed ? "#EF4444" : "#F59E0B"

        Column {
            id: bannerCol
            x: 20; y: 14
            width: parent.width - 40
            spacing: 8

            // Header row
            Item {
                width: parent.width; height: 26

                Row {
                    anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                    spacing: 10

                    Rectangle {
                        width: 22; height: 22; radius: 11
                        anchors.verticalCenter: parent.verticalCenter
                        color: isRed ? "#EF4444" : "#F59E0B"
                        Text {
                            anchors.centerIn: parent
                            text: "!"
                            color: "#05070B"
                            font.family: fTitle; font.pixelSize: 15; font.bold: true
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: isRed ? "MANUTENZIONE SCADUTA" : "SCADENZA MANUTENZIONE"
                        color: isRed ? "#FCA5A5" : "#FDE68A"
                        font.family: fTitle; font.pixelSize: 16; font.letterSpacing: 1.2
                    }
                }

                Text {
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    text: evalSnap ? ((evalSnap.dueCount + evalSnap.soonCount) + (evalSnap.dueCount + evalSnap.soonCount === 1 ? " VOCE" : " VOCI")) : ""
                    color: "#94A3B8"
                    font.family: fTitle; font.pixelSize: 12
                }
            }

            // Divider
            Rectangle {
                width: parent.width; height: 1
                color: isRed ? "#7F1D1D" : "#78350F"
            }

            // Up to 3 urgent rows
            Repeater {
                model: (evalSnap && evalSnap.bannerItems) ? evalSnap.bannerItems.length : 0
                Rectangle {
                    property var rowItem: evalSnap.bannerItems[index]
                    property bool rowRed: rowItem && rowItem.status === MaintState.ST_DUE
                    width: parent.width; height: 34; radius: 6
                    color: rowRed ? "#240B0E" : "#1F1606"
                    border.width: 1
                    border.color: rowRed ? "#7F1D1D" : "#78350F"

                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: 390; elide: Text.ElideRight
                        text: rowItem ? rowItem.name : ""
                        color: "#F8FAFC"
                        font.family: fBody; font.pixelSize: 16; font.bold: true
                    }

                    Text {
                        anchors.right: parent.right; anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: rowItem ? rowItem.urgentShort : ""
                        color: rowRed ? "#FF4D57" : "#FBBF24"
                        font.family: fTitle; font.pixelSize: 15; font.bold: true
                    }
                }
            }

            // Footer hint
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: (evalSnap && evalSnap.moreCount > 0)
                    ? ("+" + evalSnap.moreCount + " altre scadenze  \u2022  Veicolo \u2192 Manutenzione per dettagli / reset")
                    : "Veicolo \u2192 Manutenzione per dettagli / reset"
                color: "#94A3B8"
                font.family: fBody; font.pixelSize: 13
            }
        }

        // Countdown progress bar at bottom
        Rectangle {
            x: 12; y: parent.height - 6
            width: parent.width - 24; height: 3; radius: 1.5
            color: "#1E293B"
            Rectangle {
                x: 0; y: 0; height: 3; radius: 1.5
                width: Math.max(0, Math.round(parent.width * bannerProgress))
                color: isRed ? "#EF4444" : "#F59E0B"
            }
        }
    }

    // =========================================================================
    // 2) PERSISTENT DISCRETE SERVICE PILL ON STOCK BMW UIs
    // (When LOGGING is active, the persistent indicator lives in LOGGING footer)
    // =========================================================================
    Rectangle {
        id: stockPill
        visible: !loggingActive && !bannerVisible && hasAlert
        anchors.horizontalCenter: parent.horizontalCenter
        y: 14
        height: 30
        width: pillRow.implicitWidth + 24
        radius: 15
        color: "#DE0B0F17"
        border.width: 1.5
        border.color: isRed ? "#EF4444" : "#F59E0B"

        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 8

            Rectangle {
                width: 9; height: 9; radius: 4.5
                anchors.verticalCenter: parent.verticalCenter
                color: isRed ? "#EF4444" : "#F59E0B"
                opacity: isRed ? (pulseOn ? 1.0 : 0.25) : 1.0
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: evalSnap ? ("SERVICE: " + evalSnap.badgeText) : ""
                color: isRed ? "#FCA5A5" : "#FDE68A"
                font.family: fTitle
                font.pixelSize: 13
                font.letterSpacing: 0.6
            }
        }
    }
}
