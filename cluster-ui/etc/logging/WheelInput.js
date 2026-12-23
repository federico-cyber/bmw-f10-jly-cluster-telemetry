// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
.pragma library

// Steering wheel events from bmw_obd_daemon (GET /wheel), one letter each:
//   u / d = right thumbwheel one click up / down, e / E = thumbwheel short / long press,
//   v / V = voice button short / long press (only with --wheel-voice, V is left free).
// `menu` is supplied by LoggingBootstrap: isOpen(), isPageOpen(), key(name), open(), close(),
// turn(step) = thumbwheel turned while the menu is closed.
function back(menu) {
    if (menu.isPageOpen()) menu.key("back");
    else menu.close();
}

function dispatch(events, menu) {
    var list = String(events || "");
    for (var i = 0; i < list.length; i++) {
        var c = list.charAt(i);
        if (c === "v") {
            if (menu.isOpen()) back(menu);
            else menu.open();
        } else if (menu.isOpen()) {
            if (c === "u") menu.key("up");
            else if (c === "d") menu.key("down");
            else if (c === "e") menu.key("enter");
            else if (c === "E") back(menu);
        } else {
            if (c === "u") menu.turn(-1);
            else if (c === "d") menu.turn(1);
            else if (c === "e") menu.open();
        }
    }
}

// Parses a /wheel reply. Returns null when it is not one.
function parse(text) {
    var j = null;
    try { j = JSON.parse(text); } catch (e) { return null; }
    if (!j || typeof j.seq !== "number" || typeof j.ev !== "string") return null;
    return { on: Number(j.on) === 1, ok: Number(j.ok) === 1, seq: j.seq, ev: j.ev };
}
