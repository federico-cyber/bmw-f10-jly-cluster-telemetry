# SPDX-License-Identifier: GPL-3.0-or-later
from PyQt5.QtCore import QUrl, QObject
from PyQt5.QtGui import QGuiApplication
from PyQt5.QtQuick import QQuickView
from PyQt5.QtTest import QTest
import tempfile
import shutil
import os
from pathlib import Path

app = QGuiApplication([])
output = Path(os.environ.get("JLY_PREVIEWS") or tempfile.mkdtemp())
output.mkdir(exist_ok=True, parents=True)
v = QQuickView()
tmp = tempfile.TemporaryDirectory()
d = Path(tmp.name) / "logging"
shutil.copytree("cluster-ui/etc/logging", d)
for f in d.glob("*.qml"):
    f.write_text(
        f.read_text().replace(
            "/usr/share/fonts/", os.getenv("JLY_FONT_DIR", "/usr/share/fonts") + "/"
        )
    )
(d / "Preview.qml").write_text("""import QtQuick 2.12
import "LoggingState.js" as State
Item {
 id: host
 property int selectedStyle:99
 property int starts:0
 function selectStyle(id){selectedStyle=id;screen.styleId=id}
 function applyLoggingEnabled(val){if(val)starts++;screen.loggingActive=!!val}
 Component.onCompleted:State.setController(host)
 MenuVehicleStyleCustom {id: menu;visible:false}
 function restore(id){return State.restoredStyle(id)}
 function styles(mode){menu.styleMode=mode; return menu.mEntries.filter(function(id){return id > 9}).join(",")}
 function choose(id){menu.mCurrentIdx=menu.mEntries.indexOf(id);menu.applyCurrentEntry();return menu.isStyleActive(id)}

 width:1920;height:720
 QtObject {
 id: mGlobalId
 property var item: vehicle
 }
 QtObject {
 id: vehicle
 property int swcChanged:0
 property int splashEnd:0
 property int menuPageIndex:0
 property int menuBarItemIndex:0
 property int map:0
 property int dashboard:0
 property int sportMode:0
 property string mRccPrefix:""
 property int cruiseState:1
 property int cruiseSetSpeedState:1
 property int cruiseSpeed:90
 property int cruiseLimState:0
 property int cruiseLimSpeed:75
 property int doorInfo:0
 property int alarmChanged:0
 property int swcKey:2
 property int swcModes:2
 property int swcSingleDn:3
 property int swcState:0
 property int menuBarIndex:0
 property string gearString:"D6"
 property int vehicleSpeed:84
 property int tachoSpeed:2480
 property int turnLeftLight:0
 property int turnRightLight:0
 property int outSideTemp:8
 property string rtcTime:"08:42"
 property int fuelPercentage:64
 property int dte:418
 property int mainTank:35
 property int subTank:10
 property int odo:248000
 function getDriveModeItem(){return gearString ? "COMFORT" : ""}
 }
 TelemetryDashboard {
 id: screen
 objectName: "screen"
 obdDaemonReachable:true;obdThorOk:true;obdDmeOk:true;obdEgsOk:true;obdDmeAgeMs:15;obdEgsAgeMs:100;obdHz:15.3
 obdAtfOk:true;obdAtfC:74;obdOilTempC:99;obdCoolantC:89;obdBoostBar:0.36;obdBoostTgtBar:0.38;obdOilPressBar:3.26;obdOilPressTgtBar:3.3;obdBattV:14.2;obdBattSocOk:true;obdBattSocPct:78;obdDtcOk:true;obdCylOk:true;obdIatC:19;obdThrottlePct:32
 usbMounted:true;csvActive:true;csvRows:15208;csvElapsedSec:996;csvName:"f10_084200.csv"
 }
 function missing(){vehicle.gearString="";vehicle.vehicleSpeed=-1;vehicle.odo=-1;vehicle.outSideTemp=254;vehicle.fuelPercentage=255}
 function hold(){vehicle.swcState=2;vehicle.swcChanged++;vehicle.swcState=0;vehicle.swcChanged++}
 function drive(){vehicle.gearString="D6";vehicle.vehicleSpeed=24}
 function door(){vehicle.doorInfo=1-vehicle.doorInfo}
 function limit(){vehicle.cruiseLimState=1}
 function pause(){vehicle.cruiseLimState=0;vehicle.cruiseSetSpeedState=0}
 function park(){vehicle.cruiseState=0;vehicle.cruiseSetSpeedState=0;vehicle.tachoSpeed=780;vehicle.gearString="P";vehicle.vehicleSpeed=0}
 function click(){vehicle.swcState=1;vehicle.swcChanged++;vehicle.swcState=0;vehicle.swcChanged++}
}""")
v.setSource(QUrl.fromLocalFile(str(d / "Preview.qml")))
v.show()

r = v.rootObject()
assert r
s = r.findChild(QObject, "screen")
for mode in ("id7", "id8", "default"):
    assert r.styles(mode) == "99,97,98,100"
assert [r.restore(n) for n in (96, 97, 98, 99, -1)] == [97, 97, 98, 99, 99]
badge = s.findChild(QObject, "mhdBadge")
for name, style in (("Logging", 99), ("Daily", 97), ("Sport", 98), ("Alert", 98)):
    assert r.choose(style)
    assert s.property("cruiseText") == "CRUISE 90 km/h"
    if name == "Alert":
        r.limit()
        assert s.property("cruiseText") == "LIM 75 km/h"
        r.pause()
        assert s.property("cruiseText") == "CRUISE --"
        r.park()
        r.drive()
        s.setProperty("obdOilTempC", 135)
    for slot in (1, 2, 3, 4, 5, 0):
        s.setProperty("verifiedMap", slot)
        expected = str(slot) if slot in range(1, 5) else "—"
        assert badge.property("visible") and badge.property("text") == "MHD  MAP " + expected
        assert badge.property("paintedWidth") <= badge.property("width")
        s.setProperty("mapSeen", False)
        grey = badge.property("color").name()
        s.setProperty("mapSeen", True)
        assert (badge.property("color").name() != grey) == (slot in range(1, 5)), "only a slot read in this run is highlighted"
    QTest.qWait(120)
    print(
        name,
        s.property("compact"),
        s.property("heroAlertText"),
        s.property("liveSpeed"),
    )
    if name == "Alert":
        label = s.findChild(QObject, "heroAlertLabel")
        assert label and label.property("paintedWidth") <= label.property("width")
    handle = r.grabToImage()
    QTest.qWait(170)
    pic = handle.image()
    if name in ("Daily", "Sport"):
        assert pic.scaledToWidth(300).save(str(output / name.lower())+".png")
    assert pic.save(str(output / name) + ".png")
    pic.scaledToWidth(960).save(str(output / name) + "-small.png")
    assert s.property("compact") == (name in ("Daily", "Sport"))
s.setProperty("obdOilTempC", 99)
s.setProperty("obdEgsOk", False)
assert not s.property("atfTempValid")
assert s.property("cruiseText") == ""
assert r.property("starts") == 1
for style in (97, 98):
    assert r.choose(style)
    r.park()
    r.click()
    r.click()
    r.hold()
    QTest.qWait(820)
    assert s.property("styleId") == style and not s.property("showResetToast")
assert r.choose(99)
r.click()
r.click()
assert s.property("showResetToast") and badge.property("visible")
assert r.choose(97)
r.door()
assert not s.property("compact")
r.door()
assert s.property("compact")
s.setProperty("obdIatC", 61)
assert not s.property("compact")
s.setProperty("obdIatC", 30)
s.setProperty("obdBoostTgtBar", 1.0)
s.setProperty("obdBoostBar", 1.0)
s.setProperty("obdAfr", 14)
assert not s.property("compact")
s.setProperty("obdAfr", 12)
assert s.property("compact")
s.setProperty("verifiedMap", 2)
s.invalidateLogger()
assert badge.property("text") == "MHD  MAP —"
assert s.property("recorderText") == "LOGGER OFF"
assert not s.property("csvActive") and not s.property("dmeLive")
assert "spd=0" in s.acquisitionQuery()
r.missing()
for key in ("gear=", "spd=", "odo=", "out=", "fuel=", "mode=", "oil_p="):
    assert key not in s.acquisitionQuery(), s.acquisitionQuery()
assert r.choose(0)
assert not s.property("loggingActive")
print(
    "style menu / continuous session / original BC / doors / logger offline / stock OK"
)
