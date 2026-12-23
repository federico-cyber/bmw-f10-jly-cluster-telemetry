# SPDX-License-Identifier: GPL-3.0-or-later
"""Loads the real LoggingBootstrap.qml in a fake cluster and drives the menu through /wheel.

Run from the repository root with PyQt5 available (QT_QPA_PLATFORM=offscreen).
The fake menu reproduces only what our code relies on, not the vendor's own menu.
"""
import json
import os
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import shutil
from urllib.parse import parse_qs, urlparse

from PyQt5.QtCore import QUrl
from PyQt5.QtGui import QGuiApplication
from PyQt5.QtQuick import QQuickView
from PyQt5.QtTest import QTest

app = QGuiApplication(["test_wheel_menu"])
state = {"events": "", "on": 1, "asks": [], "base": 0, "broken": 0, "resets": 0}


class Daemon(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/reset":
            state["resets"] += 1
        if url.path != "/wheel":
            self.send_error(404)
            return
        if state["broken"] > 0:
            state["broken"] -= 1
            self.send_error(500)
            return
        query = parse_qs(url.query)
        after = int(query["after"][0])
        state["asks"].append((after, "menu" in query))
        seq = state["base"] + len(state["events"])
        ev = state["events"][after - state["base"]:] if state["base"] <= after <= seq else ""
        body = json.dumps({"on": state["on"], "ok": 1, "seq": seq, "ev": ev}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


srv = HTTPServer(("127.0.0.1", 0), Daemon)
threading.Thread(target=srv.serve_forever, daemon=True).start()

tmp = tempfile.TemporaryDirectory()
d = Path(tmp.name) / "logging"
shutil.copytree("cluster-ui/etc/logging", d)
for f in d.glob("*.qml"):
    f.write_text(f.read_text()
                 .replace("file:///etc/logging/", QUrl.fromLocalFile(str(d)).toString() + "/")
                 .replace("127.0.0.1:8765", f"127.0.0.1:{srv.server_port}")
                 .replace("/usr/share/fonts/", os.getenv("JLY_FONT_DIR", "/usr/share/fonts") + "/")
                 .replace('import "qrc:/functions.js" as Funcs', 'import "functions.js" as Funcs'))
(d / "functions.js").write_text(""".pragma library
var store = {loggingThemeEnabled: 1, clusterStyleId: 99};
function setProperty(k, v) { store[k] = v; }
function restore_properity(k, dflt) { return store[k] === undefined ? dflt : store[k]; }
""")
(d / "MenuPage.qml").write_text("""import QtQuick 2.12
Item {
    width: 500; height: 720
    property var got: []
    function key(code, state) { got.push(code + ":" + state); }
    property bool page: mGlobalId.item.menuPageIndex !== 0
    Loader {
        objectName: "page"
        active: parent.page
        source: active ? "MenuVehicleStyleCustom.qml" : ""
    }
}
""")
(d / "Host.qml").write_text("""import QtQuick 2.12
import "LoggingState.js" as LoggingState
Item {
    id: host
    width: 1920; height: 720
    property var mDashboard: 0
    property var mCompleted: 0
    property int closeTimerInterval: 0
    property int closeTimerFired: 0
    property alias car: vehicle
    QtObject { id: mGlobalId; property var item: vehicle; property var parent: host }
    QtObject {
        id: vehicle
        property int swcUp: 11; property int swcDown: 12; property int swcEnter: 13; property int swcBack: 14
        property int swcHome: 15; property int swcLeft: 16; property int swcRight: 17
        property int swcSingleUp: 18; property int swcSingleDn: 19; property int swcModes: 20
        property int swcKey: 0; property int swcState: 0; property int swcChanged: 0
        property int menuBarIndex: 0; property int menuPageIndex: 0; property int menuBarItemIndex: 0
        property int menuBarItemIndexSelected: 0
        property int menuPageTimerStop: 0
        property int splashEnd: 1; property int acc: 1; property int camera: 0; property int map: 0
        property int radarEnabled: 0; property int doorInfo: 0; property int notifyShow: 0
        property int dashboard: 0; property int sportMode: 0; property int driverMode: 1
        property int rightInfoIndex: 0; property int leftInfoIndex: 0; property int infoFocusIndex: 0
        property int mainTentChanged: 0; property int odo: 248000; property string rtcDate: ""
        property int tachoSpeed: 800; property int alarmChanged: 0; property string mRccPrefix: ""
        property var videoOutput: backend
    }
    QtObject { id: backend; function shell(c) {} function setShellCmd(c) {} }
    Loader { id: menuLoader; source: "MenuPage.qml" }
    Timer {
        interval: Math.max(1, host.closeTimerInterval)
        running: host.closeTimerInterval > 0 && vehicle.menuBarIndex !== 0 && !vehicle.menuPageTimerStop
        onTriggered: {
            host.closeTimerFired++;
            vehicle.menuPageIndex = 0;
            vehicle.menuBarItemIndex = 0;
            vehicle.menuBarIndex = 0;
        }
    }
    LoggingBootstrap { id: boot }
    function stockKeys() { var r = menuLoader.item.got.join(","); menuLoader.item.got = []; return r; }
    function pageIndex() { return menuLoader.item.children[0].item ? menuLoader.item.children[0].item.mCurrentIdx : -1; }
    function set(name, value) { vehicle[name] = value; }
    function get(name) { return vehicle[name]; }
    function style(v) { boot.applyLoggingEnabled(v); }
    function selected() { return boot.selectedStyle; }
    function select(v) { LoggingState.selectStyle(v); }
    function enabled() { return boot.loggingEnabled; }
    function setCloseTimer(ms) { closeTimerFired = 0; closeTimerInterval = ms; }
    function timerFired() { return closeTimerFired; }
}
""")
state["base"], state["events"] = 40, "uuu"  # clicks made before the theme started: never replayed
v = QQuickView()
v.setSource(QUrl.fromLocalFile(str(d / "Host.qml")))
assert not v.errors(), [e.toString() for e in v.errors()]
v.show()
r = v.rootObject()


def wait(check, what, ms=9000):
    for _ in range(ms // 50):
        QTest.qWait(50)
        if check():
            return
    raise AssertionError(what)


def turn(events):
    state["events"] += events
    QTest.qWait(1000)


wait(lambda: state["asks"] and state["asks"][-1][0] == 43, "the theme never asked for the buttons")
assert r.get("menuBarIndex") == 0 and r.stockKeys() == ""
assert r.selected() == 99
turn("uuudd")
assert r.selected() == 99 and r.get("menuBarIndex") == 0 and state["resets"] == 0, "menu closed: turning does nothing"
turn("E")
assert state["resets"] == 1 and r.get("menuBarIndex") == 0, "menu closed on Logging: a long press resets the peaks"
r.select(98)
turn("E")
assert state["resets"] == 1 and r.selected() == 98, "no reset on Sport"
r.select(99)
assert r.stockKeys() == "", "menu closed: the stock menu receives nothing"
assert not state["asks"][-1][1]
r.set("camera", 1)
turn("v")
turn("edE")
assert r.get("menuBarIndex") == 0 and state["resets"] == 1, "never over the camera"
r.set("camera", 0)
turn("e")
assert r.get("menuBarIndex") == 1, "a press opens the menu"
turn("E")
assert r.get("menuBarIndex") == 0 and state["resets"] == 1, "a long press closes it, without resetting"
turn("v")
assert r.get("menuBarIndex") == 1, "voice button opens the menu"
assert state["asks"][-1][1], "menu open: the daemon must know"
turn("ude")
assert r.stockKeys() == "11:1,11:0,12:1,12:0,13:1,13:0", "keys must reach the first menu level"
state["broken"] = 3
turn("u")
assert state["broken"] == 0 and r.stockKeys() == "11:1,11:0", "a few lost replies must not lose the click"
r.set("menuPageIndex", 2)
QTest.qWait(200)
start = r.pageIndex()
turn("dd")
assert r.pageIndex() == start + 2, (start, r.pageIndex())
turn("u")
assert r.pageIndex() == start + 1
assert r.stockKeys() == "", "an open page of ours takes the keys, once"
turn("E")
assert r.get("menuPageIndex") == 0 and r.get("menuBarIndex") == 1, "long press = back"
assert r.selected() == 99, "turning inside the menu does not change style"
turn("v")
assert r.get("menuBarIndex") == 0, "voice on the first level closes the menu"
r.set("menuBarIndex", 3)
r.set("menuBarIndex", 0)
turn("v")
assert r.get("menuBarIndex") == 3, "reopens the menu the stalk last opened"
assert r.get("swcKey") == 0 and r.get("swcChanged") == 0, "the stalk's own properties are never written"
turn("v")
state["base"], state["events"] = 0, "v"  # daemon restarted
QTest.qWait(700)
assert r.get("menuBarIndex") == 0, "a restarted daemon must not replay events"
# Auto-close timer reset: thumbwheel keys keep the stock 8 s timer alive via menuPageTimerStop 1->0.
turn("e")
assert r.get("menuBarIndex") != 0, "menu should open for auto-close timer test"
r.setCloseTimer(700)
for _ in range(4):
    QTest.qWait(350)
    state["events"] += "d"
    QTest.qWait(150)
    assert r.get("menuBarIndex") != 0 and r.timerFired() == 0, "wheel key must reset menu auto-close timer"
QTest.qWait(900)
assert r.get("menuBarIndex") == 0 and r.timerFired() == 1, "menu must still auto-close when idle"
state["events"] += "e"
wait(lambda: r.get("menuBarIndex") != 0, "menu should re-open")
r.set("menuPageTimerStop", 1)
state["events"] += "d"
QTest.qWait(200)
QTest.qWait(800)
assert r.get("menuPageTimerStop") == 1 and r.get("menuBarIndex") != 0 and r.timerFired() == 1, "page timer stop flag must be preserved"
r.set("menuPageTimerStop", 0)
r.setCloseTimer(0)
turn("E")
r.style(False)
QTest.qWait(300)
n = len(state["asks"])
turn("v")
assert len(state["asks"]) == n and r.get("menuBarIndex") == 0, "stock style: nothing is asked"
r.style(True)
state["on"] = 0
wait(lambda: len(state["asks"]) > n, "no ask after returning to our style")
n = len(state["asks"])
QTest.qWait(1500)
assert len(state["asks"]) == n, "daemon without --wheel: one ask every 5 s"
print("PASS: thumbwheel and voice button drive the menu")
