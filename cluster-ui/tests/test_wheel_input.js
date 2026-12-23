#!/usr/bin/env node
"use strict";
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");

const src = fs.readFileSync(path.join(__dirname, "../etc/logging/WheelInput.js"), "utf8")
    .replace(/^\s*\.pragma\s+library\s*$/m, "");
const W = vm.createContext({ JSON, Number, String });
vm.runInContext(src, W);

function run(events, open, page) {
    const log = [];
    const menu = {
        isOpen: () => open,
        isPageOpen: () => page,
        key: (k) => { log.push(k); if (k === "back") page = false; },
        open: () => { log.push("open"); open = true; },
        turn: (step) => { log.push("turn" + step); },
        close: () => { log.push("close"); open = false; },
    };
    W.dispatch(events, menu);
    return log.join(",");
}

assert.strictEqual(run("ud", false, false), "turn-1,turn1", "menu closed: turning is for the style");
assert.strictEqual(run("edde", false, false), "open,down,down,enter", "a press opens the menu, then drives it");
assert.strictEqual(run("EE", true, true), "back,close", "long press goes back, then closes");
assert.strictEqual(run("E", false, false), "", "long press is free with the menu closed");
assert.strictEqual(run("ude", true, true), "up,down,enter");
assert.strictEqual(run("v", false, false), "open");
assert.strictEqual(run("vdde", false, false), "open,down,down,enter", "events after the opening go to the menu");
assert.strictEqual(run("vv", true, true), "back,close");
assert.strictEqual(run("V", false, false), "", "a long voice press is free");
assert.strictEqual(run("V", true, true), "");
assert.strictEqual(run("", true, true), "");
assert.strictEqual(run(undefined, true, true), "");

assert.strictEqual(W.parse("x"), null);
assert.strictEqual(W.parse('{"seq":1}'), null);
const ok = W.parse('{"on":1,"ok":1,"seq":7,"ev":"ud"}');
assert.ok(ok.on && ok.ok && ok.seq === 7 && ok.ev === "ud");
assert.strictEqual(W.parse('{"on":0,"ok":0,"seq":0,"ev":""}').on, false);
console.log("PASS: steering wheel events to menu keys");
