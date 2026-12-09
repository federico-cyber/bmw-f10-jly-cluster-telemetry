#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
"""Build self-contained open-source interactive telemetry demo HTML (docs/index.html)."""
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
ROOT_DIR = TOOLS_DIR.parent
OUT_HTML = ROOT_DIR / "docs" / "index.html"


def main():
    replay_json = (TOOLS_DIR / "telemetry_replay.json").read_text(encoding="utf-8")
    html = HTML_TEMPLATE.replace("__TELEMETRY_JSON__", replay_json)
    OUT_HTML.parent.mkdir(parents=True, exist_ok=True)
    OUT_HTML.write_text(html, encoding="utf-8")
    print(f"Wrote {OUT_HTML} ({OUT_HTML.stat().st_size} bytes)")


HTML_TEMPLATE = r"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>BMW F10 JLY Digital Cluster — Open-Source Telemetry &amp; 0x6F1 DME Fix (GPLv3)</title>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Chakra+Petch:wght@600;700&family=JetBrains+Mono:wght@500;700&family=Orbitron:wght@600;700;900&family=Roboto:wght@400;500;700&display=swap">
<style>

  * { box-sizing: border-box; margin: 0; padding: 0; }
  html, body {
    width: 100%;
    height: 100%;
    background: #020305;
    color: #f1f5f9;
    font-family: 'Roboto', -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
    overflow: hidden;
  }

  body.interactive-mode {
    display: flex;
    align-items: center;
    justify-content: center;
    background: #04060a;
  }

  #stage-wrap {
    width: 1920px;
    height: 1080px;
    background: #000000;
    position: relative;
    overflow: hidden;
    transform-origin: center center;
  }

  /* Top Presentation Header (y: 0..58) */
  #pres-header {
    position: absolute;
    top: 0; left: 0; width: 1920px; height: 58px;
    background: #070a10;
    border-bottom: 1px solid #1b2432;
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 36px;
  }
  .pres-m-bar {
    position: absolute; top: 0; left: 0; width: 1920px; height: 4px;
    background: linear-gradient(90deg, #009fe3 0%, #009fe3 33.3%, #1d3f8f 33.3%, #1d3f8f 66.6%, #e31c25 66.6%, #e31c25 100%);
  }
  .pres-brand {
    font-family: 'Chakra Petch', sans-serif;
    font-size: 16px;
    letter-spacing: 0.05em;
    color: #e2e8f0;
    white-space: nowrap;
  }
  .pres-right {
    display: flex; align-items: center; gap: 12px; flex-shrink: 0;
  }
  .scene-tag {
    font-family: 'Chakra Petch', sans-serif;
    font-size: 12px;
    letter-spacing: 0.06em;
    color: #38bdf8;
    background: rgba(56, 189, 248, 0.12);
    border: 1px solid rgba(56, 189, 248, 0.35);
    padding: 6px 14px;
    border-radius: 999px;
    white-space: nowrap;
  }
  .replay-tag {
    font-family: 'Chakra Petch', sans-serif;
    font-size: 12px;
    letter-spacing: 0.05em;
    color: #4ade80;
    background: rgba(34, 197, 94, 0.12);
    border: 1px solid rgba(34, 197, 94, 0.35);
    padding: 6px 14px;
    border-radius: 999px;
    white-space: nowrap;
  }

  /* Main 1920x720 Cluster Viewport (y: 66..786) */
  #cluster-stage {
    position: absolute;
    top: 66px; left: 0;
    width: 1920px; height: 720px;
    background: #000000;
    border-top: 1px solid #161d29;
    border-bottom: 1px solid #161d29;
    overflow: hidden;
  }

  .view-layer {
    position: absolute;
    top: 0; left: 0; width: 1920px; height: 720px;
    display: none;
  }
  .view-layer.active { display: block; }

  /* ================= SCENE 1: DME FIX COMPARISON ================= */
  #view-dmefix {
    background: radial-gradient(circle at 50% 25%, #0c1422 0%, #030508 75%);
    padding: 46px 76px;
  }
  .s1-title {
    text-align: center;
    font-family: 'Chakra Petch', sans-serif;
    font-size: 40px;
    letter-spacing: 0.04em;
    color: #ffffff;
    margin-bottom: 10px;
  }
  .s1-sub {
    text-align: center;
    font-size: 21px;
    color: #94a3b8;
    margin-bottom: 34px;
  }
  .s1-cols {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 44px;
    height: 495px;
  }
  .s1-card {
    background: #0b1018;
    border: 1.5px solid #243044;
    border-radius: 18px;
    padding: 32px 36px;
    position: relative;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
  }
  .s1-card.before { border-top: 6px solid #FF2A36; }
  .s1-card.after  { border-top: 6px solid #22C55E; box-shadow: 0 0 40px rgba(34, 197, 94, 0.12); }
  .s1-badge {
    display: inline-block;
    font-family: 'Chakra Petch', sans-serif;
    font-size: 16px;
    padding: 6px 16px;
    border-radius: 999px;
    margin-bottom: 16px;
    align-self: flex-start;
  }
  .s1-badge.red   { background: rgba(255,42,54,0.16); color: #ff6b73; border: 1px solid rgba(255,42,54,0.45); }
  .s1-badge.green { background: rgba(34,197,94,0.16); color: #4ade80; border: 1px solid rgba(34,197,94,0.45); }
  .s1-card h2 {
    font-family: 'Chakra Petch', sans-serif;
    font-size: 28px;
    margin-bottom: 18px;
    color: #fff;
  }
  .diag-row {
    background: #06090f;
    border: 1px solid #1e293b;
    border-radius: 10px;
    padding: 14px 18px;
    margin-bottom: 12px;
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 19px;
  }
  .diag-status-bad  { font-family: 'Chakra Petch', sans-serif; color: #FF2A36; font-size: 17px; }
  .diag-status-ok   { font-family: 'Chakra Petch', sans-serif; color: #22C55E; font-size: 17px; }
  .s1-foot {
    font-size: 17px;
    color: #94a3b8;
    padding-top: 10px;
    border-top: 1px solid #1e293b;
  }

  /* ================= SCENE 2: STOCK STYLES UPGRADE ================= */
  #view-stock {
    background: radial-gradient(circle at 50% 45%, #0b111c 0%, #020305 78%);
    padding: 40px 90px;
  }
  .s2-head {
    display: flex; justify-content: space-between; align-items: center;
    margin-bottom: 26px;
  }
  .s2-head h2 {
    font-family: 'Chakra Petch', sans-serif; font-size: 26px; color: #fff; white-space: nowrap;
  }
  .s2-pill {
    font-family: 'Chakra Petch', sans-serif; font-size: 13px; white-space: nowrap;
    padding: 8px 18px; border-radius: 999px;
    background: rgba(0, 200, 255, 0.14); color: #00C8FF; border: 1px solid rgba(0, 200, 255, 0.4);
  }
  .s2-grid {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 28px 40px;
    margin-top: 14px;
  }
  .stock-gauge-box {
    background: #090d14;
    border: 1.5px solid #233044;
    border-radius: 14px;
    padding: 24px 28px;
    height: 185px;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
  }
  .stock-top {
    display: flex; justify-content: space-between; align-items: baseline;
  }
  .stock-lbl {
    font-family: 'Chakra Petch', sans-serif; font-size: 22px; color: #cbd5e1;
    letter-spacing: 0.05em;
  }
  .stock-readout {
    display: flex; align-items: baseline; gap: 6px;
  }
  .stock-val {
    font-family: 'Orbitron', sans-serif; font-size: 46px;
  }
  .stock-unit {
    font-family: 'Chakra Petch', sans-serif; font-size: 22px; color: #cbd5e1;
  }
  .skew-bars {
    display: flex; gap: 14px; align-items: center;
  }
  .skew-seg {
    flex: 1; height: 28px;
    background: #1b2432;
    transform: skewX(-18deg);
    border-radius: 3px;
    border: 1px solid #2d3b52;
  }
  .stock-note {
    font-size: 16px; color: #94a3b8;
    display: flex; justify-content: space-between;
  }
  .s2-legend {
    margin-top: 28px;
    background: #080c13;
    border: 1px solid #1e293b;
    border-radius: 12px;
    padding: 16px 26px;
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 18px;
  }
  .leg-dots { display: flex; gap: 26px; font-family: 'Chakra Petch', sans-serif; font-size: 15px; }
  .dot-lbl { display: flex; align-items: center; gap: 8px; }
  .dot-sq { width: 16px; height: 16px; border-radius: 4px; display: inline-block; }

  /* ================= SCENES 3-6A: REAL PRO TELEMETRY 1920x720 ================= */
  #view-logging {
    background: #000000;
    position: relative;
  }
  .log-m-stripe {
    position: absolute; left: 390px; top: 1px; width: 1140px; height: 4px;
    display: flex;
  }
  .log-m-stripe div { flex: 1; height: 4px; }

  .top-strip {
    position: absolute; left: 390px; top: 6px; width: 1140px; height: 30px;
    display: flex; align-items: center; justify-content: space-between;
    padding: 0 8px;
  }
  .top-group { display: flex; align-items: center; gap: 10px; }
  .turn-arrow { font-size: 20px; color: #334155; font-weight: bold; }
  .top-txt { font-family: 'Chakra Petch', sans-serif; font-size: 14px; color: #cbd5e1; }
  .pill-badge {
    font-family: 'Chakra Petch', sans-serif;
    font-size: 12px;
    padding: 3px 11px;
    border-radius: 999px;
    border: 1px solid #334155;
    background: #0c121b;
    color: #94a3b8;
    letter-spacing: 0.04em;
  }
  .pill-green { background: #052e16; border-color: #22c55e; color: #4ade80; }
  .pill-blue  { background: #082f49; border-color: #00C8FF; color: #38bdf8; }
  .pill-amber { background: #451a03; border-color: #FF9E0B; color: #fbbf24; }
  .pill-red   { background: #450a0a; border-color: #FF2A36; color: #fca5a5; }

  /* Maxi RPM Panel (280..1640, y: 38..162, h: 124) */
  .rpm-panel {
    position: absolute; left: 280px; top: 38px; width: 1360px; height: 124px;
    background: #070a10;
    border: 1.5px solid #243044;
    border-radius: 10px;
  }
  .rpm-ticks {
    position: absolute; left: 22px; top: 6px; width: 980px; height: 22px;
    display: flex; justify-content: space-between;
    font-family: 'Chakra Petch', sans-serif; font-size: 14px; color: #94a3b8;
  }
  .shift-tri {
    position: absolute; top: 8px; font-size: 16px; color: #FF9E0B;
    transform: translateX(-50%);
  }
  .rpm-bars {
    position: absolute; left: 22px; top: 32px; width: 980px; height: 78px;
    display: flex; gap: 4px; align-items: stretch;
  }
  .rpm-seg {
    flex: 1;
    background: #171e2b;
    transform: skewX(-14deg);
    border-radius: 2px;
  }
  .rpm-readout {
    position: absolute; right: 20px; top: 10px; width: 320px; height: 102px;
    display: flex; align-items: center; justify-content: space-between;
  }
  .rpm-num-box { text-align: left; }
  .rpm-big {
    font-family: 'Orbitron', sans-serif; font-size: 46px; color: #ffffff; line-height: 1.05;
  }
  .rpm-meta {
    font-family: 'Chakra Petch', sans-serif; font-size: 13px; color: #94a3b8; margin-top: 4px;
  }
  .shift-pill {
    width: 132px; height: 84px;
    border-radius: 10px;
    background: #101622;
    border: 1.5px solid #263244;
    display: flex; flex-direction: column; align-items: center; justify-content: center;
    opacity: 0.35;
  }
  .shift-pill.on {
    opacity: 1;
    background: #b91c1c;
    border-color: #ff4d57;
    box-shadow: 0 0 28px rgba(255, 42, 54, 0.85);
  }
  .shift-pill-txt {
    font-family: 'Orbitron', sans-serif; font-size: 20px; color: #ffffff;
  }
  .shift-pill-sub {
    font-family: 'Chakra Petch', sans-serif; font-size: 11px; color: #fecaca; margin-top: 3px;
  }

  /* Stepped Left & Right Cards (exact F10 bezel geometry) */
  .m-card {
    position: absolute;
    height: 118px;
    background: #080c13;
    border: 1.5px solid #222d3f;
    border-radius: 10px;
    padding: 10px 16px;
    display: flex; flex-direction: column; justify-content: space-between;
  }
  .m-card-head {
    display: flex; justify-content: space-between; align-items: baseline;
  }
  .m-card-title {
    font-family: 'Chakra Petch', sans-serif; font-size: 17px; color: #cbd5e1; letter-spacing: 0.04em;
  }
  .m-card-val-wrap { display: flex; align-items: baseline; gap: 6px; }
  .m-card-val {
    font-family: 'Orbitron', sans-serif; font-size: 36px; line-height: 1; color: #fff;
  }
  .m-card-unit {
    font-family: 'Chakra Petch', sans-serif; font-size: 15px; color: #94a3b8;
  }
  .m-bar-track {
    width: 100%; height: 18px; background: #141c28; border-radius: 4px; overflow: hidden;
    border: 1px solid #233044;
    display: flex; gap: 3px; padding: 2px;
  }
  .m-bar-fill {
    height: 100%; border-radius: 2px; background: #22C55E;
  }
  .m-card-sub {
    font-family: 'Chakra Petch', sans-serif; font-size: 12px; color: #94a3b8;
    display: flex; justify-content: space-between;
  }

  /* Center Column (x: 666..1254) */
  .hero-box {
    position: absolute; left: 666px; top: 168px; width: 588px; height: 286px;
    background: #080c13;
    border: 1.5px solid #28364b;
    border-radius: 12px;
    padding: 14px;
    display: flex; gap: 14px;
  }
  .gear-box {
    width: 210px; height: 100%;
    background: #04060a;
    border: 1.5px solid #28364b;
    border-radius: 10px;
    display: flex; flex-direction: column; align-items: center; justify-content: space-between;
    padding: 10px 8px;
  }
  .gear-box.shift-flash {
    background: #7f1d1d;
    border-color: #ff4d57;
    box-shadow: 0 0 26px rgba(255,42,54,0.65);
  }
  .gear-lbl { font-family: 'Chakra Petch', sans-serif; font-size: 14px; color: #94a3b8; }
  .gear-val { font-family: 'Orbitron', sans-serif; font-size: 86px; color: #38bdf8; line-height: 1; }
  .gear-val.shift-txt { font-size: 36px; color: #ffffff; }
  .gear-sub { font-family: 'Chakra Petch', sans-serif; font-size: 13px; color: #cbd5e1; }

  .speed-box {
    flex: 1; height: 100%;
    display: flex; flex-direction: column; justify-content: space-between; align-items: center;
    padding: 2px 4px;
  }
  .alert-banner {
    width: 100%; height: 38px;
    border-radius: 8px;
    display: flex; align-items: center; justify-content: center;
    font-family: 'Chakra Petch', sans-serif; font-size: 12px; letter-spacing: 0.03em;
    white-space: nowrap;
    background: #052e16; border: 1px solid #22c55e; color: #4ade80;
  }
  .alert-banner.warn { background: #451a03; border-color: #FF9E0B; color: #fbbf24; }
  .alert-banner.crit { background: #7f1d1d; border-color: #FF2A36; color: #ffffff; }
  .speed-lbl { font-family: 'Chakra Petch', sans-serif; font-size: 14px; color: #64748b; }
  .speed-val { font-family: 'Orbitron', sans-serif; font-size: 104px; color: #ffffff; line-height: 1; }
  .speed-bottom {
    width: 100%; display: flex; justify-content: space-between; align-items: center;
  }
  .atf-cold-pill {
    font-family: 'Chakra Petch', sans-serif; font-size: 12px;
    padding: 3px 10px; border-radius: 999px;
    background: #082f49; border: 1px solid #00C8FF; color: #00C8FF;
    visibility: hidden;
  }
  .atf-cold-pill.show { visibility: visible; }
  .kmh-lbl { font-family: 'Chakra Petch', sans-serif; font-size: 16px; color: #94a3b8; }

  /* CYL 1-6 Panel */
  .cyl-panel {
    position: absolute; left: 666px; top: 464px; width: 588px; height: 203px;
    background: #080c13;
    border: 1.5px solid #222d3f;
    border-radius: 12px;
    padding: 10px 14px;
  }
  .cyl-head {
    display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px;
  }
  .cyl-title { font-family: 'Chakra Petch', sans-serif; font-size: 11px; color: #e2e8f0; white-space: nowrap; }
  .cyl-sub   { font-family: 'Chakra Petch', sans-serif; font-size: 10px; color: #4ade80; white-space: nowrap; }
  .cyl-grid {
    display: grid; grid-template-columns: repeat(6, 88px); gap: 6px;
  }
  .cyl-tile {
    height: 152px;
    background: #04060a;
    border: 1px solid #243044;
    border-radius: 8px;
    padding: 7px 6px;
    display: flex; flex-direction: column; align-items: center; justify-content: space-between;
  }
  .cyl-name { font-family: 'Chakra Petch', sans-serif; font-size: 14px; color: #94a3b8; }
  .cyl-mini { font-family: 'Chakra Petch', sans-serif; font-size: 10px; color: #64748b; }
  .cyl-corr { font-family: 'Orbitron', sans-serif; font-size: 17px; color: #22C55E; }
  .cyl-bar  { width: 66px; height: 6px; border-radius: 3px; background: #22C55E; }
  .cyl-misf-box {
    width: 52px; height: 24px; border-radius: 5px;
    background: #0f172a;
    display: flex; align-items: center; justify-content: center;
    font-family: 'Orbitron', sans-serif; font-size: 15px; color: #e2e8f0;
  }

  /* Warm-Up Trinity chip strip */
  .trinity-chips { display: flex; gap: 8px; }
  .tri-chip {
    flex: 1; text-align: center; padding: 3px 6px; border-radius: 6px;
    font-family: 'Chakra Petch', sans-serif; font-size: 12px;
    border: 1px solid #243044; background: #04060a;
  }
  .tri-24 { display: flex; gap: 3px; height: 18px; }
  .tri-seg { flex: 1; background: #172030; border-radius: 2px; }

  /* Engine & Session Log 2x2 */
  .mot-grid {
    display: grid; grid-template-columns: 1fr 1fr; gap: 6px 10px;
  }
  .mot-cell {
    background: #04060a; border: 1px solid #1f2a3c; border-radius: 6px;
    padding: 5px 10px; height: 35px;
    display: flex; align-items: center; justify-content: space-between;
  }
  .mot-k { font-family: 'Chakra Petch', sans-serif; font-size: 12px; color: #94a3b8; }
  .mot-v { font-family: 'Orbitron', sans-serif; font-size: 14px; color: #e2e8f0; }

  /* Footer Bar */
  .log-footer {
    position: absolute; left: 110px; top: 675px; width: 1700px; height: 36px;
    background: #080c13; border: 1px solid #222d3f; border-radius: 8px;
    padding: 0 18px;
    display: flex; align-items: center; justify-content: space-between;
    font-family: 'Chakra Petch', sans-serif; font-size: 14px;
  }

  /* 4x DSC Overlay Toast during Scene 3 */
  #dsc-overlay {
    position: absolute;
    left: 560px; top: 240px; width: 800px;
    background: rgba(8, 12, 19, 0.94);
    border: 2px solid #00C8FF;
    border-radius: 16px;
    padding: 24px 32px;
    text-align: center;
    box-shadow: 0 18px 60px rgba(0, 0, 0, 0.85);
    display: none;
    z-index: 20;
  }
  #dsc-overlay.show { display: block; }
  .dsc-title { font-family: 'Chakra Petch', sans-serif; font-size: 26px; color: #fff; margin-bottom: 14px; }
  .dsc-dots { display: flex; justify-content: center; gap: 18px; margin-bottom: 14px; }
  .dsc-dot {
    width: 132px; height: 48px; border-radius: 10px;
    border: 1.5px solid #334155; background: #0f172a;
    display: flex; align-items: center; justify-content: center;
    font-family: 'Chakra Petch', sans-serif; font-size: 13px; color: #64748b;
    white-space: nowrap;
  }
  .dsc-dot.hit {
    background: #082f49; border-color: #00C8FF; color: #ffffff;
    box-shadow: 0 0 18px rgba(0, 200, 255, 0.5);
  }
  .dsc-state { font-size: 17px; color: #94a3b8; }

  /* ================= SCENE 6B: COMMERCIAL CLOSE ================= */
  #view-close {
    background: radial-gradient(circle at 50% 35%, #0e1726 0%, #030508 78%);
    padding: 42px 86px;
  }
  .close-title {
    text-align: center; font-family: 'Chakra Petch', sans-serif; font-size: 38px; color: #fff;
    margin-bottom: 8px;
  }
  .close-sub {
    text-align: center; font-size: 20px; color: #94a3b8; margin-bottom: 30px;
  }
  .kpi-row {
    display: grid; grid-template-columns: repeat(4, 1fr); gap: 22px; margin-bottom: 28px;
  }
  .kpi-tile {
    background: #090e17; border: 1.5px solid #243248; border-radius: 14px;
    padding: 22px 16px; text-align: center;
  }
  .kpi-big { font-family: 'Orbitron', sans-serif; font-size: 40px; color: #00C8FF; margin-bottom: 6px; }
  .kpi-txt { font-size: 17px; color: #cbd5e1; }
  .pkg-row {
    display: grid; grid-template-columns: repeat(3, 1fr); gap: 22px; margin-bottom: 24px;
  }
  .pkg-tile {
    background: #0a0f18; border: 1.5px solid #243248; border-radius: 14px;
    padding: 20px 22px;
  }
  .pkg-tile h3 { font-family: 'Chakra Petch', sans-serif; font-size: 20px; color: #4ade80; margin-bottom: 8px; }
  .pkg-tile p  { font-size: 16px; color: #cbd5e1; line-height: 1.45; }
  .close-note {
    text-align: center; font-size: 18px; color: #e2e8f0;
    background: rgba(0, 159, 227, 0.12); border: 1px solid rgba(0, 159, 227, 0.4);
    border-radius: 10px; padding: 12px 20px;
  }

  /* ================= BOTTOM CAPTION / SUBTITLE AREA (y: 792..1080) ================= */
  #caption-bar {
    position: absolute;
    left: 0; top: 792px; width: 1920px; height: 288px;
    background: #05070b;
    padding: 24px 80px 20px;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
  }
  .cap-title {
    font-family: 'Chakra Petch', sans-serif;
    font-size: 28px;
    color: #ffffff;
    margin-bottom: 8px;
    letter-spacing: 0.02em;
  }
  .cap-body {
    font-size: 22px;
    color: #cbd5e1;
    line-height: 1.4;
    max-width: 1720px;
  }
  .cap-bottom {
    display: flex; align-items: center; justify-content: space-between; gap: 24px;
    padding-top: 12px;
    border-top: 1px solid #161e2b;
  }
  .progress-wrap {
    flex: 1; height: 8px; background: #141c28; border-radius: 999px; overflow: hidden;
  }
  .progress-fill {
    height: 100%; width: 0%;
    background: linear-gradient(90deg, #009fe3, #22c55e);
  }
  .time-lbl {
    font-family: 'Chakra Petch', sans-serif; font-size: 16px; color: #94a3b8;
    min-width: 140px; text-align: right;
  }

  /* Interactive Player Controls (hidden during headless render) */
  #player-controls {
    display: none;
    gap: 10px;
    align-items: center;
  }
  body.interactive-mode #player-controls {
    display: flex;
  }
  .pbtn {
    background: #131c2b; color: #e2e8f0; border: 1px solid #2c3b52;
    border-radius: 6px; padding: 6px 12px; font-size: 13px; cursor: pointer;
    font-family: 'Chakra Petch', sans-serif;
  }
  .pbtn:hover { background: #1e293b; border-color: #38bdf8; }
</style>
</head>
<body>
<div id="stage-wrap">
  <div id="pres-header">
    <div class="pres-m-bar"></div>
    <div class="pres-brand">BMW F10 JLY DIGITAL CLUSTER &bull; OPEN-SOURCE TELEMETRY &amp; 0x6F1 DME FIX (GPLv3)</div>
    <div class="pres-right">
      <span id="hdr-replay" class="replay-tag">BMW F10 535i N55 &bull; LIVE REPLAY</span>
      <span id="hdr-scene" class="scene-tag">01 / 06 &bull; DME FIX</span>
    </div>
  </div>

  <div id="cluster-stage">
    <!-- SCENE 1: DME FIX -->
    <div id="view-dmefix" class="view-layer">
      <div class="s1-title">BMW DME Engine-Running Diagnostic Lockout &mdash; Solved 100% in Software</div>
      <div class="s1-sub">Eliminates the #1 compatibility issue reported by BMW tuning &amp; diagnostic users (MHD / BimmerLink / ISTA)</div>
      <div class="s1-cols">
        <div class="s1-card before">
          <div>
            <span class="s1-badge red">BEFORE &bull; STOCK CLUSTER BEHAVIOR</span>
            <h2>DME Unreachable With Engine Running</h2>
            <div class="diag-row"><span>Ignition ON / Engine OFF</span><span class="diag-status-ok">CONNECTED</span></div>
            <div class="diag-row"><span>Engine Running (Cold Start)</span><span class="diag-status-bad">TIMEOUT (ISTA S 0392)</span></div>
            <div class="diag-row"><span>MHD Flasher / BimmerLink Logging</span><span class="diag-status-bad">DROPPED / BLOCKED</span></div>
            <div class="diag-row"><span>Workshop Workaround Required</span><span class="diag-status-bad">OEM SWAP / LAUNCH / AUTEL</span></div>
          </div>
          <div class="s1-foot">Impact: Dropped MHD/BimmerLink sessions, ISTA S0392 timeouts, and unintended ACSM airbag clears on cold starts.</div>
        </div>
        <div class="s1-card after">
          <div>
            <span class="s1-badge green">AFTER &bull; OPEN-SOURCE SOFTWARE FIX</span>
            <h2>100% Stable Diagnostics From Cold Start</h2>
            <div class="diag-row"><span>Engine Running (1st Cold Start)</span><span class="diag-status-ok">DME 100% ONLINE</span></div>
            <div class="diag-row"><span>MHD / BimmerLink / xHP / BMW ISTA</span><span class="diag-status-ok">ALL WORKING NORMALLY</span></div>
            <div class="diag-row"><span>Hardware / Wiring / Flash Risk</span><span class="diag-status-ok">ZERO FLASH WRITES</span></div>
            <div class="diag-row"><span>Bonus: ICM Checksum Root Cause</span><span class="diag-status-ok">MAPPED (D016DD)</span></div>
          </div>
          <div class="s1-foot">Method: Pure volatile SRAM guard (version-gated) or zero-mod double-start workaround. 100% reversible.</div>
        </div>
      </div>
    </div>

    <!-- SCENE 2: STOCK STYLES UPGRADE -->
    <div id="view-stock" class="view-layer">
      <div class="s2-head">
        <h2>Stock BMW Styles &mdash; Real Numeric &amp; 4-Color Thermal Upgrade</h2>
        <span class="s2-pill">INTEGRATED INTO FACTORY BMW THEMES</span>
      </div>
      <div class="s2-grid">
        <div class="stock-gauge-box">
          <div class="stock-top">
            <span class="stock-lbl">ENGINE OIL TEMP</span>
            <div class="stock-readout"><span id="st-oil-v" class="stock-val" style="color:#00C8FF">48</span><span class="stock-unit">&deg;C</span></div>
          </div>
          <div id="st-oil-bars" class="skew-bars"></div>
          <div class="stock-note"><span>Auto &deg;C / &deg;F unit sync</span><span id="st-oil-state">COLD (&lt;90&deg;C)</span></div>
        </div>
        <div class="stock-gauge-box">
          <div class="stock-top">
            <span class="stock-lbl">COOLANT H2O TEMP</span>
            <div class="stock-readout"><span id="st-h2o-v" class="stock-val" style="color:#00C8FF">52</span><span class="stock-unit">&deg;C</span></div>
          </div>
          <div id="st-h2o-bars" class="skew-bars"></div>
          <div class="stock-note"><span>Sport target calibration</span><span id="st-h2o-state">WARMING UP</span></div>
        </div>
        <div class="stock-gauge-box">
          <div class="stock-top">
            <span class="stock-lbl">BATTERY VOLTAGE</span>
            <div class="stock-readout"><span id="st-bat-v" class="stock-val" style="color:#ffffff">12.4</span><span class="stock-unit">V</span></div>
          </div>
          <div id="st-bat-bars" class="skew-bars"></div>
          <div class="stock-note"><span>Engine-off vs charging guard</span><span id="st-bat-state">IGNITION ON</span></div>
        </div>
        <div class="stock-gauge-box">
          <div class="stock-top">
            <span class="stock-lbl">OIL PRESSURE</span>
            <div class="stock-readout"><span id="st-op-v" class="stock-val" style="color:#22C55E">44</span><span class="stock-unit">%</span></div>
          </div>
          <div id="st-op-bars" class="skew-bars"></div>
          <div class="stock-note"><span>Live CAN readout overlay</span><span id="st-op-state">NOMINAL</span></div>
        </div>
      </div>
      <div class="s2-legend">
        <span>Pure GPU QML overlay &mdash; zero Launcher binary modification</span>
        <div class="leg-dots">
          <span class="dot-lbl"><span class="dot-sq" style="background:#00C8FF"></span>COLD</span>
          <span class="dot-lbl"><span class="dot-sq" style="background:#22C55E"></span>OPTIMAL</span>
          <span class="dot-lbl"><span class="dot-sq" style="background:#FF9E0B"></span>HOT</span>
          <span class="dot-lbl"><span class="dot-sq" style="background:#FF2A36"></span>OVERHEAT</span>
        </div>
      </div>
    </div>

    <!-- SCENES 3-6A: PRO TELEMETRY v4.8 (1920x720) -->
    <div id="view-logging" class="view-layer">
      <div class="log-m-stripe">
        <div style="background:#009fe3"></div>
        <div style="background:#1d3f8f"></div>
        <div style="background:#e31c25"></div>
      </div>

      <div class="top-strip">
        <div class="top-group">
          <span class="turn-arrow">&#9664;</span>
          <span class="top-txt">12:44 &bull; <span id="l-outt">16&deg;C</span></span>
          <span id="l-obd-pill" class="pill-badge pill-green">OBD LIVE 15.3 Hz</span>
        </div>
        <div class="top-group">
          <span id="l-shifttgt-pill" class="pill-badge pill-blue">SHIFT TARGET: 6.5K</span>
        </div>
        <div class="top-group">
          <span id="l-dtc-pill" class="pill-badge pill-green">DTC OK</span>
          <span id="l-mode-pill" class="pill-badge pill-amber">SPORT</span>
          <span id="l-usb-pill" class="pill-badge pill-blue">USB REC &#9679;</span>
          <span class="turn-arrow">&#9654;</span>
        </div>
      </div>

      <!-- Maxi RPM Panel -->
      <div class="rpm-panel">
        <div class="rpm-ticks">
          <span>0</span><span>1</span><span>2</span><span>3</span><span>4</span>
          <span style="color:#22C55E">5</span><span style="color:#FF9E0B">6</span>
          <span style="color:#FF2A36">7</span><span style="color:#FF2A36">8</span>
        </div>
        <div id="l-shift-tri" class="shift-tri" style="left: 810px;">&#9660;</div>
        <div id="l-rpm-bars" class="rpm-bars"></div>
        <div class="rpm-readout">
          <div class="rpm-num-box">
            <div id="l-rpm-val" class="rpm-big">0</div>
            <div id="l-rpm-meta" class="rpm-meta">LIM 7.0K &bull; PK 6263</div>
          </div>
          <div id="l-shift-pill" class="shift-pill">
            <div class="shift-pill-txt">SHIFT!</div>
            <div class="shift-pill-sub">AUDIO BEEP</div>
          </div>
        </div>
      </div>

      <!-- LEFT COLUMN (Bezel-stepped geometry) -->
      <div class="m-card" style="left:175px; top:168px; width:479px;">
        <div class="m-card-head">
          <span class="m-card-title">OIL TEMP</span>
          <div class="m-card-val-wrap"><span id="l-oil-v" class="m-card-val">95</span><span class="m-card-unit">&deg;C</span></div>
        </div>
        <div class="m-bar-track"><div id="l-oil-bar" class="m-bar-fill" style="width:66%"></div></div>
        <div class="m-card-sub"><span id="l-oil-st">OPTIMAL &ge;90&deg;C</span><span>DME SENSOR</span></div>
      </div>

      <div class="m-card" style="left:85px; top:293px; width:569px;">
        <div class="m-card-head">
          <span class="m-card-title">COOLANT H2O</span>
          <div class="m-card-val-wrap"><span id="l-h2o-v" class="m-card-val">84</span><span class="m-card-unit">&deg;C</span></div>
        </div>
        <div class="m-bar-track"><div id="l-h2o-bar" class="m-bar-fill" style="width:62%"></div></div>
        <div class="m-card-sub"><span id="l-h2o-st">SPORT TARGET &ge;80&deg;C</span><span>HYST 76&deg;C</span></div>
      </div>

      <div class="m-card" style="left:50px; top:418px; width:604px;">
        <div class="m-card-head">
          <span class="m-card-title">8HP OIL TEMP</span>
          <div class="m-card-val-wrap"><span id="l-atf-v" class="m-card-val">63</span><span class="m-card-unit">&deg;C</span></div>
        </div>
        <div class="m-bar-track"><div id="l-atf-bar" class="m-bar-fill" style="width:52%"></div></div>
        <div class="m-card-sub"><span id="l-atf-st">ZF 8HP45 EGS LIVE</span><span>WARM &ge;55&deg;C</span></div>
      </div>

      <div class="m-card" style="left:45px; top:543px; width:609px;">
        <div class="m-card-head">
          <span class="m-card-title">FUEL TANK</span>
          <div class="m-card-val-wrap"><span id="l-fuel-v" class="m-card-val">63</span><span class="m-card-unit">%</span></div>
        </div>
        <div class="m-bar-track"><div id="l-fuel-bar" class="m-bar-fill" style="width:63%; background:#38bdf8"></div></div>
        <div class="m-card-sub"><span>ODO 148,200 KM</span><span>MCU HYBRID BUS</span></div>
      </div>

      <!-- CENTER HERO & CYL 1-6 -->
      <div class="hero-box">
        <div id="l-gear-box" class="gear-box">
          <span class="gear-lbl">GEAR</span>
          <span id="l-gear-val" class="gear-val">M3</span>
          <span id="l-gear-sub" class="gear-sub">ZF 8HP45</span>
        </div>
        <div class="speed-box">
          <div id="l-alert-banner" class="alert-banner">ALL SYSTEMS OK &bull; READY</div>
          <div class="speed-lbl">SPEED</div>
          <div id="l-spd-val" class="speed-val">89</div>
          <div class="speed-bottom">
            <span id="l-atf-cold" class="atf-cold-pill">8HP COLD (32&deg;)</span>
            <span class="kmh-lbl">KM/H</span>
          </div>
        </div>
      </div>

      <div class="cyl-panel">
        <div class="cyl-head">
          <span class="cyl-title">CYL 1&ndash;6 &bull; TIMING &amp; MISFIRE</span>
          <span class="cyl-sub">4s PEAK HOLD &bull; LOAD-FILTERED</span>
        </div>
        <div id="l-cyl-grid" class="cyl-grid"></div>
      </div>

      <!-- RIGHT COLUMN (Mirrored bezel-stepped geometry) -->
      <!-- Card 1A: Warm-Up Trinity -->
      <div id="l-card-trinity" class="m-card" style="left:1266px; top:168px; width:479px;">
        <div class="m-card-head">
          <span class="m-card-title">WARM-UP TRINITY</span>
          <div class="m-card-val-wrap"><span id="l-tri-pct" class="m-card-val" style="color:#00C8FF">45</span><span class="m-card-unit">%</span></div>
        </div>
        <div class="trinity-chips">
          <div id="chip-oil" class="tri-chip" style="color:#00C8FF">OIL 42&deg;</div>
          <div id="chip-h2o" class="tri-chip" style="color:#00C8FF">H2O 54&deg;</div>
          <div id="chip-atf" class="tri-chip" style="color:#00C8FF">8HP 32&deg;</div>
        </div>
        <div id="l-tri-bars" class="tri-24"></div>
      </div>

      <!-- Card 1B: Throttle vs Pedal -->
      <div id="l-card-throttle" class="m-card" style="left:1266px; top:168px; width:479px; display:none;">
        <div class="m-card-head">
          <span class="m-card-title">THROTTLE %</span>
          <div class="m-card-val-wrap"><span id="l-thr-v" class="m-card-val" style="color:#38bdf8">99</span><span class="m-card-unit">%</span></div>
        </div>
        <div class="m-bar-track"><div id="l-thr-bar" class="m-bar-fill" style="width:99%; background:#38bdf8"></div></div>
        <div class="m-card-sub"><span id="l-ped-st">PEDAL: 100%</span><span id="l-cut-pill" style="color:#4ade80">NO THROTTLE CUT</span></div>
      </div>

      <!-- Card 2: Real Boost -->
      <div class="m-card" style="left:1266px; top:293px; width:569px;">
        <div class="m-card-head">
          <span class="m-card-title">REAL BOOST</span>
          <div class="m-card-val-wrap"><span id="l-bst-v" class="m-card-val" style="color:#00C8FF">1.06</span><span class="m-card-unit">BAR</span></div>
        </div>
        <div class="m-bar-track"><div id="l-bst-bar" class="m-bar-fill" style="width:65%; background:#00C8FF"></div></div>
        <div class="m-card-sub"><span id="l-bst-tgt">TGT: 1.00 BAR &bull; PK: 1.16 BAR</span><span id="l-ovb-st">PRE-TB REAL</span></div>
      </div>

      <!-- Card 3: Real Oil Pressure -->
      <div class="m-card" style="left:1266px; top:418px; width:604px;">
        <div class="m-card-head">
          <span class="m-card-title">OIL PRESSURE</span>
          <div class="m-card-val-wrap"><span id="l-op-v" class="m-card-val" style="color:#22C55E">4.5</span><span class="m-card-unit">BAR</span></div>
        </div>
        <div class="m-bar-track"><div id="l-op-bar" class="m-bar-fill" style="width:72%; background:#22C55E"></div></div>
        <div class="m-card-sub"><span id="l-op-tgt">TGT: 4.5 BAR</span><span>RPM-LINKED GUARD</span></div>
      </div>

      <!-- Card 4: Engine & Session Log (2x2) -->
      <div class="m-card" style="left:1266px; top:543px; width:609px; padding:8px 14px;">
        <div class="m-card-head" style="margin-bottom:4px;">
          <span class="m-card-title" style="font-size:14px;">ENGINE &amp; SESSION LOG</span>
          <span id="l-csv-cnt" style="font-family:'Chakra Petch',sans-serif; font-size:12px; color:#4ade80;">CSV ACTIVE</span>
        </div>
        <div class="mot-grid">
          <div class="mot-cell"><span class="mot-k">BATTERY</span><span id="l-bat-v" class="mot-v" style="color:#22C55E">14.2 V</span></div>
          <div class="mot-cell"><span class="mot-k">IAT AIR</span><span id="l-iat-v" class="mot-v" style="color:#38bdf8">20&deg;C</span></div>
          <div class="mot-cell"><span class="mot-k">AFR / LAM</span><span id="l-afr-v" class="mot-v">12.4 / 0.84</span></div>
          <div class="mot-cell"><span class="mot-k">USB MEM</span><span class="mot-v" style="color:#4ade80">18% (24 GB)</span></div>
        </div>
      </div>

      <!-- Footer -->
      <div class="log-footer">
        <span id="l-footer-dtc" style="color:#4ade80;">DME FAULT MEMORY: NO ACTIVE FAULTS (READ-ONLY MONITOR)</span>
        <span style="color:#94a3b8;">4x DSC: TOGGLE &bull; 2x BC: RESET PEAKS &bull; 95-COL USB CSV</span>
      </div>

      <!-- 4x DSC Overlay -->
      <div id="dsc-overlay">
        <div class="dsc-title">4x DSC BUTTON QUICK-TOGGLE (INSTANT ENTRY / EXIT)</div>
        <div class="dsc-dots">
          <div id="dsc-1" class="dsc-dot">1x TRACT</div>
          <div id="dsc-2" class="dsc-dot">2x COMF</div>
          <div id="dsc-3" class="dsc-dot">3x TRACT</div>
          <div id="dsc-4" class="dsc-dot">4x COMF &#10003;</div>
        </div>
        <div id="dsc-sub" class="dsc-state">Even press count restores original DSC state + plays native confirmation beep</div>
      </div>
    </div>

    <!-- SCENE 6B: OPEN-SOURCE COMMUNITY SUMMARY -->
    <div id="view-close" class="view-layer">
      <div class="close-title">Open-Source BMW F10 JLY Telemetry &amp; 0x6F1 Fix</div>
      <div class="close-sub">Released under GNU GPLv3 for the BMW enthusiast &amp; car-hacking community</div>
      <div class="kpi-row">
        <div class="kpi-tile"><div class="kpi-big">23</div><div class="kpi-txt">ECUs Hit by 0x6F1 Clear-DTC</div></div>
        <div class="kpi-tile"><div class="kpi-big">15.3 Hz</div><div class="kpi-txt">Real THOR Wi-Fi Telemetry</div></div>
        <div class="kpi-tile"><div class="kpi-big">95</div><div class="kpi-txt">Synchronized USB CSV Channels</div></div>
        <div class="kpi-tile"><div class="kpi-big">GPLv3</div><div class="kpi-txt">100% Open Source &amp; Reversible</div></div>
      </div>
      <div class="pkg-row">
        <div class="pkg-tile">
          <h3>0x6F1 DME Lockout Fix</h3>
          <p>Full PT-CAN timeline + STM32 analysis explaining ISTA S0392 lockouts, plus version-gated SRAM fix &amp; double-start workaround.</p>
        </div>
        <div class="pkg-tile">
          <h3>PRO TELEMETRY &amp; Daemon</h3>
          <p>Static ARM64 C daemon (read-only UDS 0x22 / 0x2C), native ALSA shift beep, live DTCs, IBS battery SoH/SoC, and 1920&times;720 QML UI.</p>
        </div>
        <div class="pkg-tile">
          <h3>14-Item Service Tracker</h3>
          <p>BC-stalk navigable maintenance tracker with Check-Control startup alerts, persistent SQLite storage, and USB JSON import/export.</p>
        </div>
      </div>
      <div class="close-note">
        <strong>GitHub:</strong> github.com/federico-cyber/bmw-f10-jly-cluster-telemetry &bull; By Federico Battistella &mdash; A.R. AUTO Ricambi (arautoricambi.com)
      </div>
    </div>
  </div>

  <!-- BOTTOM CAPTION & PLAYER BAR -->
  <div id="caption-bar">
    <div>
      <div id="cap-title" class="cap-title">1. BMW DME Diagnostic Lockout &mdash; Solved 100% in Software</div>
      <div id="cap-body" class="cap-body">MHD, BimmerLink, xHP, and BMW ISTA now connect cleanly from the first cold start with engine running &mdash; zero hardware changes.</div>
    </div>
    <div class="cap-bottom">
      <div id="player-controls">
        <button id="btn-play" class="pbtn" onclick="togglePlay()">Pause</button>
        <button class="pbtn" onclick="jumpTo(0.2)">1. DME Fix</button>
        <button class="pbtn" onclick="jumpTo(8.2)">2. Stock UI</button>
        <button class="pbtn" onclick="jumpTo(16.5)">3. 4x DSC</button>
        <button class="pbtn" onclick="jumpTo(22.5)">4. Trinity</button>
        <button class="pbtn" onclick="jumpTo(30.2)">5. Road Pull</button>
        <button class="pbtn" onclick="jumpTo(43.2)">6. DTC &amp; Close</button>
        <a class="pbtn" href="videos.html" style="text-decoration:none; border-color:#38bdf8; color:#38bdf8;">Real In-Car Videos</a>
      </div>
      <div class="progress-wrap"><div id="prog-fill" class="progress-fill"></div></div>
      <div id="time-lbl" class="time-lbl">00.0 / 52.0 s</div>
    </div>
  </div>
</div>

<script>
const TELEMETRY = __TELEMETRY_JSON__;
const TOTAL_DUR = 52.0;

// Build static DOM helpers once
(function initDOM() {
  const rpmBars = document.getElementById("l-rpm-bars");
  for (let i = 0; i < 64; i++) {
    const d = document.createElement("div");
    d.className = "rpm-seg";
    rpmBars.appendChild(d);
  }
  const triBars = document.getElementById("l-tri-bars");
  for (let i = 0; i < 24; i++) {
    const d = document.createElement("div");
    d.className = "tri-seg";
    triBars.appendChild(d);
  }
  ["st-oil-bars", "st-h2o-bars", "st-bat-bars", "st-op-bars"].forEach(id => {
    const el = document.getElementById(id);
    for (let i = 0; i < 4; i++) {
      const s = document.createElement("div");
      s.className = "skew-seg";
      el.appendChild(s);
    }
  });
  const cylGrid = document.getElementById("l-cyl-grid");
  for (let i = 1; i <= 6; i++) {
    const tile = document.createElement("div");
    tile.className = "cyl-tile";
    tile.innerHTML =
      `<div class="cyl-name">C${i}</div>` +
      `<div class="cyl-mini">CORR</div>` +
      `<div id="c-corr-${i}" class="cyl-corr">0.0&deg;</div>` +
      `<div id="c-bar-${i}" class="cyl-bar"></div>` +
      `<div class="cyl-mini">MISF</div>` +
      `<div id="c-misf-${i}" class="cyl-misf-box">0</div>`;
    cylGrid.appendChild(tile);
  }
})();

function clamp(v, a, b) { return Math.max(a, Math.min(b, v)); }
function lerp(a, b, u) { return a + (b - a) * clamp(u, 0, 1); }

function sampleWindow(arr, tRel) {
  if (!arr || !arr.length) return null;
  if (tRel <= arr[0].t_rel) return arr[0];
  if (tRel >= arr[arr.length - 1].t_rel) return arr[arr.length - 1];
  for (let i = 0; i < arr.length - 1; i++) {
    if (arr[i + 1].t_rel >= tRel) {
      const a = arr[i], b = arr[i + 1];
      const span = Math.max(0.001, b.t_rel - a.t_rel);
      const u = (tRel - a.t_rel) / span;
      return {
        rpm: lerp(a.rpm, b.rpm, u),
        spd: Math.round(lerp(a.spd, b.spd, u)),
        gear: u < 0.5 ? a.gear : b.gear,
        mode: a.mode,
        oil: lerp(a.oil, b.oil, u),
        h2o: lerp(a.h2o, b.h2o, u),
        atf: lerp(a.atf, b.atf, u),
        iat: lerp(a.iat, b.iat, u),
        out_t: a.out_t,
        boost: lerp(a.boost, b.boost, u),
        boost_tgt: lerp(a.boost_tgt, b.boost_tgt, u),
        thr: lerp(a.thr, b.thr, u),
        ped: lerp(a.ped, b.ped, u),
        oil_p: lerp(a.oil_p, b.oil_p, u),
        oil_p_tgt: lerp(a.oil_p_tgt, b.oil_p_tgt, u),
        afr: lerp(a.afr, b.afr, u),
        lam: lerp(a.lam, b.lam, u),
        batt: lerp(a.batt, b.batt, u),
        fuel: Math.round(lerp(a.fuel, b.fuel, u)),
        corr: a.corr.map((v, k) => lerp(v, b.corr[k], u)),
        misf: a.misf,
      };
    }
  }
  return arr[arr.length - 1];
}

function setSkewBar(id, count, color) {
  const segs = document.getElementById(id).children;
  for (let i = 0; i < segs.length; i++) {
    segs[i].style.background = i < count ? color : "#1b2432";
    segs[i].style.borderColor = i < count ? "#ffffff44" : "#2d3b52";
  }
}

function updateLoggingUI(s, opts) {
  const redLimit = opts.redLimit || 7000;
  const shiftTarget = opts.shiftTarget || 6500;
  const shiftActive = !!opts.shiftActive;
  const trinityCold = !!opts.trinityCold;
  const dtcCode = opts.dtcCode || "";

  // Top strip
  document.getElementById("l-outt").textContent = Math.round(s.out_t) + "\u00B0C";
  const obdPill = document.getElementById("l-obd-pill");
  if (opts.obdConnecting) {
    obdPill.className = "pill-badge pill-amber";
    obdPill.textContent = "OBD LINKING...";
  } else {
    obdPill.className = "pill-badge pill-green";
    obdPill.textContent = "OBD LIVE 15.3 Hz";
  }
  document.getElementById("l-shifttgt-pill").textContent = "SHIFT TARGET: " + (shiftTarget / 1000).toFixed(1) + "K";
  document.getElementById("l-mode-pill").textContent = s.mode || "SPORT";

  const dtcPill = document.getElementById("l-dtc-pill");
  const footerDtc = document.getElementById("l-footer-dtc");
  if (dtcCode) {
    dtcPill.className = "pill-badge pill-amber";
    dtcPill.textContent = "DTC 1: " + dtcCode;
    footerDtc.style.color = "#fbbf24";
    footerDtc.textContent = "DME FAULT MEMORY (READ-ONLY): " + dtcCode + " (CONF, ACT) \u2022 LOGGED TO dme_dtc.log";
  } else {
    dtcPill.className = "pill-badge pill-green";
    dtcPill.textContent = "DTC OK";
    footerDtc.style.color = "#4ade80";
    footerDtc.textContent = "DME FAULT MEMORY: NO ACTIVE FAULTS (READ-ONLY MONITOR)";
  }

  // RPM Bar (64 segments, 0..8000 RPM)
  const rpmSegs = document.getElementById("l-rpm-bars").children;
  const lit = Math.round(clamp(s.rpm / 8000, 0, 1) * 64);
  const redSeg = Math.round(clamp(redLimit / 8000, 0, 1) * 64);
  const warnSeg = Math.max(0, redSeg - 8);
  for (let i = 0; i < 64; i++) {
    if (i < lit) {
      if (shiftActive) rpmSegs[i].style.background = "#FF2A36";
      else if (i >= redSeg) rpmSegs[i].style.background = "#FF2A36";
      else if (i >= warnSeg) rpmSegs[i].style.background = "#FF9E0B";
      else if (i >= 18) rpmSegs[i].style.background = "#22C55E";
      else rpmSegs[i].style.background = "#00C8FF";
    } else {
      rpmSegs[i].style.background = i >= redSeg ? "#321318" : "#171e2b";
    }
  }
  document.getElementById("l-shift-tri").style.left = (22 + clamp(shiftTarget / 8000, 0, 1) * 980) + "px";
  document.getElementById("l-rpm-val").textContent = Math.round(s.rpm);
  document.getElementById("l-rpm-meta").textContent = "LIM " + (redLimit / 1000).toFixed(1) + "K \u2022 PK " + Math.round(opts.peakRpm || 6263);
  document.getElementById("l-shift-pill").className = shiftActive ? "shift-pill on" : "shift-pill";

  // Left Thermal Trinity
  const oilCol = s.oil >= 130 ? "#FF2A36" : s.oil >= 120 ? "#FF9E0B" : s.oil >= 90 ? "#22C55E" : "#00C8FF";
  document.getElementById("l-oil-v").textContent = Math.round(s.oil);
  document.getElementById("l-oil-v").style.color = oilCol;
  document.getElementById("l-oil-bar").style.background = oilCol;
  document.getElementById("l-oil-bar").style.width = clamp((s.oil - 20) / 120 * 100, 8, 100) + "%";
  document.getElementById("l-oil-st").textContent = s.oil >= 90 ? "OPTIMAL \u226590\u00B0C" : "COLD (<90\u00B0C)";

  const h2oCol = s.h2o >= 113 ? "#FF2A36" : s.h2o >= 107 ? "#FF9E0B" : s.h2o >= 80 ? "#22C55E" : "#00C8FF";
  document.getElementById("l-h2o-v").textContent = Math.round(s.h2o);
  document.getElementById("l-h2o-v").style.color = h2oCol;
  document.getElementById("l-h2o-bar").style.background = h2oCol;
  document.getElementById("l-h2o-bar").style.width = clamp((s.h2o - 20) / 105 * 100, 8, 100) + "%";
  document.getElementById("l-h2o-st").textContent = s.h2o >= 80 ? "SPORT TARGET \u226580\u00B0C" : "WARMING UP (<80\u00B0C)";

  const atfCol = s.atf >= 120 ? "#FF2A36" : s.atf >= 105 ? "#FF9E0B" : s.atf >= 55 ? "#22C55E" : "#00C8FF";
  document.getElementById("l-atf-v").textContent = Math.round(s.atf);
  document.getElementById("l-atf-v").style.color = atfCol;
  document.getElementById("l-atf-bar").style.background = atfCol;
  document.getElementById("l-atf-bar").style.width = clamp((s.atf - 10) / 115 * 100, 8, 100) + "%";
  document.getElementById("l-atf-st").textContent = s.atf >= 55 ? "ZF 8HP45 WARM" : "COLD 8HP PROTECTION";

  document.getElementById("l-fuel-v").textContent = s.fuel;
  document.getElementById("l-fuel-bar").style.width = clamp(s.fuel, 5, 100) + "%";

  // Center Hero
  const gbox = document.getElementById("l-gear-box");
  const gval = document.getElementById("l-gear-val");
  if (shiftActive) {
    gbox.className = "gear-box shift-flash";
    gval.className = "gear-val shift-txt";
    gval.textContent = "SHIFT!";
    document.getElementById("l-gear-sub").textContent = "CHANGE NOW (" + s.gear + ")";
  } else {
    gbox.className = "gear-box";
    gval.className = "gear-val";
    gval.textContent = s.gear;
    document.getElementById("l-gear-sub").textContent = "ZF 8HP45";
  }

  document.getElementById("l-spd-val").textContent = s.spd;
  const atfColdPill = document.getElementById("l-atf-cold");
  if (s.atf < 55) {
    atfColdPill.textContent = "8HP COLD (" + Math.round(s.atf) + "\u00B0)";
    atfColdPill.className = "atf-cold-pill show";
  } else {
    atfColdPill.className = "atf-cold-pill";
  }

  // Throttle cut detector
  const thrCut = (s.ped >= 85 && s.thr < 75);
  const banner = document.getElementById("l-alert-banner");
  if (dtcCode) {
    banner.className = "alert-banner crit";
    banner.textContent = "DME ERR: " + dtcCode + " (ACTIVE DTC)";
  } else if (thrCut) {
    banner.className = "alert-banner crit";
    banner.textContent = "THROTTLE CUT DETECTED (PED 100% / THR " + Math.round(s.thr) + "%)";
  } else if (shiftActive) {
    banner.className = "alert-banner warn";
    banner.textContent = "OPTIMAL SHIFT POINT (" + (shiftTarget / 1000).toFixed(1) + "K RPM)";
  } else if (trinityCold) {
    banner.className = "alert-banner warn";
    banner.textContent = "COLD ENGINE / 8HP \u2022 REDLINE CAPPED";
  } else {
    banner.className = "alert-banner";
    banner.textContent = "ALL SYSTEMS OK \u2022 TELEMETRY LIVE";
  }

  // Cylinders C1-C6
  for (let i = 1; i <= 6; i++) {
    const cv = s.corr[i - 1] || 0;
    const mv = s.misf[i - 1] || 0;
    const cEl = document.getElementById("c-corr-" + i);
    const bEl = document.getElementById("c-bar-" + i);
    const mEl = document.getElementById("c-misf-" + i);
    const col = cv <= -4.6 ? "#FF2A36" : cv <= -2.6 ? "#FF9E0B" : "#22C55E";
    cEl.textContent = cv.toFixed(1) + "\u00B0";
    cEl.style.color = col;
    bEl.style.background = col;
    mEl.textContent = mv;
    mEl.style.color = mv >= 3 ? "#FF2A36" : "#e2e8f0";
  }

  // Right Card 1: Trinity vs Throttle
  const cardTri = document.getElementById("l-card-trinity");
  const cardThr = document.getElementById("l-card-throttle");
  if (trinityCold) {
    cardTri.style.display = "flex";
    cardThr.style.display = "none";
    const pct = Math.round(clamp(Math.min(s.oil / 90, s.h2o / 80, s.atf / 55) * 100, 12, 100));
    document.getElementById("l-tri-pct").textContent = pct;
    document.getElementById("chip-oil").textContent = "OIL " + Math.round(s.oil) + "\u00B0";
    document.getElementById("chip-oil").style.color = s.oil >= 90 ? "#22C55E" : "#00C8FF";
    document.getElementById("chip-h2o").textContent = "H2O " + Math.round(s.h2o) + "\u00B0";
    document.getElementById("chip-h2o").style.color = s.h2o >= 80 ? "#22C55E" : "#00C8FF";
    document.getElementById("chip-atf").textContent = "8HP " + Math.round(s.atf) + "\u00B0";
    document.getElementById("chip-atf").style.color = s.atf >= 55 ? "#22C55E" : "#00C8FF";
    const segs = document.getElementById("l-tri-bars").children;
    const litT = Math.round(pct / 100 * 24);
    for (let i = 0; i < 24; i++) {
      segs[i].style.background = i < litT ? (pct >= 100 ? "#22C55E" : "#00C8FF") : "#172030";
    }
  } else {
    cardTri.style.display = "none";
    cardThr.style.display = "flex";
    document.getElementById("l-thr-v").textContent = Math.round(s.thr);
    document.getElementById("l-thr-v").style.color = thrCut ? "#FF2A36" : "#38bdf8";
    document.getElementById("l-thr-bar").style.width = clamp(s.thr, 2, 100) + "%";
    document.getElementById("l-thr-bar").style.background = thrCut ? "#FF2A36" : "#38bdf8";
    document.getElementById("l-ped-st").textContent = "PEDAL: " + Math.round(s.ped) + "%";
    const cutPill = document.getElementById("l-cut-pill");
    cutPill.textContent = thrCut ? "THROTTLE CUT!" : "PEDAL SYNC OK";
    cutPill.style.color = thrCut ? "#FF2A36" : "#4ade80";
  }

  // Right Card 2: Boost
  const ovb = s.boost >= s.boost_tgt + 0.30;
  document.getElementById("l-bst-v").textContent = s.boost.toFixed(2);
  document.getElementById("l-bst-v").style.color = ovb ? "#FF2A36" : s.boost > 0.1 ? "#00C8FF" : "#94a3b8";
  document.getElementById("l-bst-bar").style.width = clamp(s.boost / 1.5 * 100, 4, 100) + "%";
  document.getElementById("l-bst-bar").style.background = ovb ? "#FF2A36" : "#00C8FF";
  document.getElementById("l-bst-tgt").textContent = "TGT: " + s.boost_tgt.toFixed(2) + " BAR \u2022 PK: " + (opts.peakBoost || 1.37).toFixed(2) + " BAR";
  document.getElementById("l-ovb-st").textContent = ovb ? "OVERBOOST!" : "PRE-TB REAL";
  document.getElementById("l-ovb-st").style.color = ovb ? "#FF2A36" : "#94a3b8";

  // Right Card 3: Oil Pressure
  document.getElementById("l-op-v").textContent = s.oil_p.toFixed(1);
  document.getElementById("l-op-bar").style.width = clamp(s.oil_p / 6.0 * 100, 8, 100) + "%";
  document.getElementById("l-op-tgt").textContent = "TGT: " + s.oil_p_tgt.toFixed(1) + " BAR";

  // Right Card 4: Engine & Session Log
  document.getElementById("l-bat-v").textContent = s.batt.toFixed(1) + " V";
  document.getElementById("l-iat-v").textContent = Math.round(s.iat) + "\u00B0C";
  document.getElementById("l-afr-v").textContent = s.afr.toFixed(1) + " / " + s.lam.toFixed(2);
}

function setCaption(sceneBadge, title, body, t) {
  document.getElementById("hdr-scene").textContent = sceneBadge;
  document.getElementById("cap-title").textContent = title;
  document.getElementById("cap-body").textContent = body;
  document.getElementById("prog-fill").style.width = clamp(t / TOTAL_DUR * 100, 0, 100) + "%";
  document.getElementById("time-lbl").textContent = t.toFixed(1).padStart(4, "0") + " / " + TOTAL_DUR.toFixed(1) + " s";
}

function showView(id) {
  ["view-dmefix", "view-stock", "view-logging", "view-close"].forEach(v => {
    document.getElementById(v).className = (v === id) ? "view-layer active" : "view-layer";
  });
}

window.renderAtTime = function(t) {
  t = clamp(t, 0, TOTAL_DUR);
  document.getElementById("dsc-overlay").className = "";

  if (t < 8.0) {
    showView("view-dmefix");
    setCaption(
      "01 / 06 \u2022 DME FIX",
      "1. BMW DME Engine-Running Diagnostic Lockout \u2014 Solved 100% via Software",
      "MHD, BimmerLink, xHP, and ISTA communicate cleanly from cold start with engine running \u2014 zero hardware mods or scan tools.",
      t
    );
  } else if (t < 16.0) {
    showView("view-stock");
    const u = clamp((t - 8.5) / 5.5, 0, 1);
    const oil = Math.round(lerp(48, 96, u));
    const h2o = Math.round(lerp(52, 84, u));
    const bat = lerp(12.4, 14.2, clamp(u * 1.4, 0, 1));
    const op = Math.round(lerp(28, 46, u));

    const oilCol = oil >= 90 ? "#22C55E" : "#00C8FF";
    document.getElementById("st-oil-v").textContent = oil;
    document.getElementById("st-oil-v").style.color = oilCol;
    document.getElementById("st-oil-state").textContent = oil >= 90 ? "OPTIMAL (\u226590\u00B0C)" : "COLD (<90\u00B0C)";
    setSkewBar("st-oil-bars", oil >= 90 ? 3 : 1, oilCol);

    const h2oCol = h2o >= 80 ? "#22C55E" : "#00C8FF";
    document.getElementById("st-h2o-v").textContent = h2o;
    document.getElementById("st-h2o-v").style.color = h2oCol;
    document.getElementById("st-h2o-state").textContent = h2o >= 80 ? "SPORT TARGET (\u226580\u00B0C)" : "WARMING UP";
    setSkewBar("st-h2o-bars", h2o >= 80 ? 3 : 2, h2oCol);

    document.getElementById("st-bat-v").textContent = bat.toFixed(1);
    document.getElementById("st-bat-state").textContent = bat > 13.2 ? "ALTERNATOR ACTIVE" : "IGNITION ON";
    setSkewBar("st-bat-bars", bat > 13.5 ? 4 : 2, "#E5E7EB");

    document.getElementById("st-op-v").textContent = op;
    setSkewBar("st-op-bars", 2, "#22C55E");

    setCaption(
      "02 / 06 \u2022 STOCK STYLES UPGRADE",
      "2. Stock BMW Themes Upgraded With Numeric Readouts & 4-Color Thermal Bars",
      "Real \u00B0C/\u00B0F, Battery V, and Oil Pressure % rendered natively inside factory-style BMW themes using zero-lag GPU QML.",
      t
    );
  } else if (t < 22.0) {
    showView("view-logging");
    const idleSample = Object.assign({}, TELEMETRY.pull_a[0], {
      rpm: 680, spd: 0, gear: "P", boost: 0.0, boost_tgt: 0.0, thr: 3, ped: 0, oil_p: 2.6, oil_p_tgt: 2.6, afr: 14.7, lam: 1.0, oil: 94, h2o: 82, atf: 62
    });
    const linking = t < 19.3;
    updateLoggingUI(idleSample, { obdConnecting: linking, redLimit: 7000, shiftTarget: 6500, peakRpm: 6263 });

    const ov = document.getElementById("dsc-overlay");
    if (t < 20.3) {
      ov.className = "show";
      document.getElementById("dsc-1").className = t >= 16.9 ? "dsc-dot hit" : "dsc-dot";
      document.getElementById("dsc-2").className = t >= 17.4 ? "dsc-dot hit" : "dsc-dot";
      document.getElementById("dsc-3").className = t >= 17.9 ? "dsc-dot hit" : "dsc-dot";
      document.getElementById("dsc-4").className = t >= 18.4 ? "dsc-dot hit" : "dsc-dot";
    }
    setCaption(
      "03 / 06 \u2022 4x DSC TOGGLE",
      "3. Instant 4x DSC Quick-Toggle & Built-in Wi-Fi OBD Engine (Zero Phone Needed)",
      "4 quick DSC presses enter PRO TELEMETRY (returning DSC to its exact starting state), play a native speaker beep, and connect OBD at ~15 Hz.",
      t
    );
  } else if (t < 29.0) {
    showView("view-logging");
    const u = clamp((t - 22.5) / 4.8, 0, 1);
    const oil = lerp(42, 95, u);
    const h2o = lerp(54, 84, u);
    const atf = lerp(32, 62, u);
    const isCold = (oil < 90 || h2o < 80 || atf < 55);
    const redLim = isCold ? Math.round(lerp(3000, 6200, u)) : 7000;
    const warmSample = Object.assign({}, TELEMETRY.pull_a[0], {
      rpm: 740, spd: 0, gear: "D1", boost: -0.05, boost_tgt: 0.0, thr: 4, ped: 0, oil_p: 2.9, oil_p_tgt: 2.8, afr: 14.7, lam: 1.0,
      oil: oil, h2o: h2o, atf: atf
    });
    updateLoggingUI(warmSample, { trinityCold: isCold, redLimit: redLim, shiftTarget: 6500, peakRpm: 6263 });
    setCaption(
      "04 / 06 \u2022 THERMAL TRINITY",
      "4. Engine + ZF 8HP Gearbox Warm-Up Trinity & Dynamic Cold Redline Protection",
      "Dynamically caps redline while Engine Oil, Coolant, or 8HP ATF are cold, then auto-switches to Throttle % + Throttle-Cut monitor when warm.",
      t
    );
  } else if (t < 43.0) {
    showView("view-logging");
    let sample;
    let shiftActive = false;
    let shiftTarget = 6400;
    if (t < 36.2) {
      const tRel = clamp(t - 30.2, 0, 5.8);
      sample = sampleWindow(TELEMETRY.pull_a, tRel);
      shiftTarget = 6400;
      shiftActive = (t >= 34.15 && t <= 34.85);
    } else {
      const tRel = clamp(t - 36.46, 0, 6.27);
      sample = sampleWindow(TELEMETRY.pull_b, tRel);
      shiftTarget = 6100;
      shiftActive = (t >= 40.35 && t <= 41.05);
    }
    updateLoggingUI(sample, {
      trinityCold: false,
      redLimit: 7000,
      shiftTarget: shiftTarget,
      shiftActive: shiftActive,
      peakRpm: 6263,
      peakBoost: 1.37
    });
    setCaption(
      "05 / 06 \u2022 REAL ROAD TELEMETRY",
      "5. Live 1:1 Replay From Real BMW F10 535i Road Logs (DME + ZF 8HP @ 15 Hz)",
      "Real pre-throttle Boost (BAR), Oil Pressure (BAR), 6-cyl Timing/Misfire, Throttle-Cut detection, SHIFT! flash + native audio beep, and 95-col USB CSV.",
      t
    );
  } else if (t < 46.5) {
    showView("view-logging");
    const dtcSample = Object.assign({}, TELEMETRY.pull_b[0], {
      rpm: 710, spd: 0, gear: "D1", boost: 0.0, boost_tgt: 0.0, thr: 3, ped: 0, oil_p: 2.7, oil_p_tgt: 2.7, afr: 14.7, lam: 1.0
    });
    const showFault = (t < 45.2);
    updateLoggingUI(dtcSample, {
      trinityCold: false,
      redLimit: 7000,
      shiftTarget: 6500,
      dtcCode: showFault ? "118402" : "",
      peakRpm: 6263,
      peakBoost: 1.37
    });
    setCaption(
      "06 / 06 \u2022 READ-ONLY DTC MONITOR",
      "6. Live Engine Fault (DTC) Reader & Dedicated USB Diagnostic Log",
      "Reads engine fault codes strictly read-only at low load (never during WOT pulls), alerts on screen, and logs changes to dme_dtc.log.",
      t
    );
  } else {
    showView("view-close");
    setCaption(
      "SUMMARY \u2022 OPEN SOURCE (GPLv3)",
      "Full Source, PT-CAN Findings & Tools Open-Sourced Under GPLv3",
      "Explore the 0x6F1 root cause, static ARM64 C OBD daemon, QML cluster UI, and safe packaging tools on GitHub.",
      t
    );
  }
};

// Interactive player loop when not running in headless ?render=1 mode
const isRender = new URLSearchParams(window.location.search).get("render") === "1";
let curT = 0;
let playing = !isRender;
let lastTs = null;

function scaleStage() {
  if (isRender) return;
  const wrap = document.getElementById("stage-wrap");
  const sx = window.innerWidth / 1920;
  const sy = window.innerHeight / 1080;
  const s = Math.min(sx, sy);
  wrap.style.transform = "scale(" + s + ")";
}

window.togglePlay = function() {
  playing = !playing;
  document.getElementById("btn-play").textContent = playing ? "Pause" : "Play";
};
window.jumpTo = function(sec) {
  curT = clamp(sec, 0, TOTAL_DUR);
  window.renderAtTime(curT);
};

if (!isRender) {
  document.body.classList.add("interactive-mode");
  window.addEventListener("resize", scaleStage);
  scaleStage();
  window.renderAtTime(0);
  function loop(ts) {
    if (lastTs !== null && playing) {
      curT += (ts - lastTs) / 1000.0;
      if (curT > TOTAL_DUR) curT = 0;
      window.renderAtTime(curT);
    }
    lastTs = ts;
    requestAnimationFrame(loop);
  }
  requestAnimationFrame(loop);
} else {
  window.renderAtTime(0);
}
</script>
</body>
</html>
"""

if __name__ == "__main__":
    main()
