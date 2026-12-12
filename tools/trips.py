#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Build a self-contained, private HTML report from dated JLY log directories."""

import argparse
from collections import Counter, defaultdict
from statistics import median
import csv
from dataclasses import dataclass
from datetime import date, datetime
from hashlib import blake2b
import math
import os
from pathlib import Path
import re
from tempfile import NamedTemporaryFile
from typing import NamedTuple, Optional


class Sample(NamedTuple):
    ms: int
    signature: bytes
    dme: bool
    egs: bool
    rpm: Optional[float]
    oil: Optional[float]
    atf: Optional[float]
    boost: Optional[float]
    batt: Optional[float]
    odo: Optional[float]
    codes: Optional[str]
    stft: Optional[float]
    ltft: Optional[float]
    boost_target: Optional[float]
    pressure: Optional[float]
    pressure_target: Optional[float]
    misfires: tuple


@dataclass
class Session:
    day: date
    clock: Optional[datetime]
    rows: list
    files: int = 1

    def follows(self, other):
        if not self.clock or not other.clock or self.day != other.day:
            return False
        # The MCU clock can jump by a minute. Only join consecutive, nearby
        # segments with consistent uptime and odometer, or an exact replay.
        first, last = self.rows[0], other.rows[-1]
        delta = first.ms - last.ms
        elapsed = (self.clock - other.clock).total_seconds()
        if abs(elapsed - (first.ms - other.rows[0].ms) / 1000) > 180:
            return False
        if delta <= 0:
            return any(x.signature == first.signature for x in reversed(other.rows))
        return (
            elapsed >= 0
            and delta <= 15000
            and first.odo
            and last.odo
            and 0 <= first.odo - last.odo <= 1
        )


def number(value):
    try:
        n = float(value)
        return n if math.isfinite(n) and abs(n) <= 1e8 else None
    except (ValueError, TypeError):
        return None


def sample(data, fields):
    ms = data["ts_ms"]
    if (
        not re.fullmatch(r"[0-9]{1,14}", ms)
        or data["dme_ok"] not in ("0", "1")
        or data["egs_ok"] not in ("0", "1")
    ):
        return None
    dme, egs = data["dme_ok"] == "1", data["egs_ok"] == "1"
    codes = data.get("dme_dtc", "-").upper()
    if not dme or not re.fullmatch(r"[0-9A-F]{6}(;[0-9A-F]{6})*", codes):
        codes = "" if dme and data.get("dme_dtc_cnt") == "0" else None
    atf = number(data.get("atf_temp_c"))
    sig = blake2b(repr(fields).encode(), digest_size=16).digest()
    return Sample(
        int(ms),
        sig,
        dme,
        egs,
        number(data.get("rpm")) if dme else None,
        number(data.get("oil_temp_c")) if dme else None,
        atf if egs and atf != -99 else None,
        number(data.get("boost_bar")) if dme else None,
        number(data.get("batt_v")) if dme else None,
        number(data.get("odo_km")),
        codes,
        number(data.get("stft")) if dme else None,
        number(data.get("ltft")) if dme else None,
        number(data.get("boost_tgt_bar")) if dme else None,
        number(data.get("oil_press_bar")) if dme else None,
        number(data.get("oil_press_tgt_bar")) if dme else None,
        tuple(number(data.get(f"misf_c{i}")) if dme else None for i in range(1, 7)),
    )


def segments(path, day, quality):
    clock = None
    match = re.fullmatch(r"f10_(\d{8}_\d{6})(?:_\d+)?", path.stem)
    if match:
        try:
            clock = datetime.strptime(match[1], "%Y%m%d_%H%M%S")
        except ValueError:
            pass  # Never merge files named with a malformed clock.
    rows = []
    with path.open(encoding="utf-8-sig", errors="replace", newline="") as src:
        reader = csv.reader(src)
        keys = next(reader, [])
        if not {"ts_ms", "dme_ok", "egs_ok", "rpm"} <= set(keys):
            quality["unsupported"] += 1
            return
        for fields in reader:
            row = (
                sample(dict(zip(keys, fields)), fields)
                if len(keys) == len(fields)
                else None
            )
            if row is None:
                quality["bad"] += 1
                continue
            if rows and (row.ms < rows[-1].ms or row.ms - rows[-1].ms > 21600000):
                yield Session(day, None, rows)
                rows, clock = [], None
                quality["reset"] += 1
            rows.append(row)
    if rows:
        yield Session(day, clock, rows)
    else:
        quality["empty"] += 1


def load(root):
    quality = Counter()
    sessions = []
    for folder in sorted(root.iterdir()):
        if not folder.is_dir() or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", folder.name):
            continue
        try:
            day = date.fromisoformat(folder.name)
        except ValueError:
            quality["invalid_dates"] += 1
            continue
        parts = []
        for path in sorted(folder.glob("f10_*.csv")):
            quality["files"] += 1
            parts.extend(segments(path, day, quality))
        # Filename lexical order may put short fragments after their successor.
        groups = []
        for part in sorted(parts, key=lambda s: s.rows[0].ms):
            matches = [group for group in groups if part.follows(group)]
            if len(matches) == 1:
                group = matches[0]
                group.rows.extend(part.rows)
                group.files += 1
                group.rows.sort(key=lambda x: x.ms)
            else:
                groups.append(part)
        for group in groups:
            unique = {x.signature: x for x in group.rows}
            quality["replayed"] += len(group.rows) - len(unique)
            group.rows = list(unique.values())
        sessions.extend(sorted(groups, key=lambda s: s.clock or datetime.min))
    return sessions[::-1], quality


def gaps(rows):
    return [(x.ms, y.ms) for x, y in zip(rows, rows[1:]) if y.ms - x.ms > 1500]


def fmt(n, digits=0):
    return "—" if n is None else f"{n:,.{digits}f}".translate(str.maketrans(",.", ".,"))


def duration(ms):
    minutes, seconds = divmod(round(ms / 1000), 60)
    return f"{minutes}′ {seconds:02d}″"


def trace(rows, holes):
    # Peak envelope, fixed scales for direct comparison across recordings.
    origin = rows[0].ms
    span = max(1, rows[-1].ms - origin)

    def x(ms):
        return (ms - origin) * 950 / span

    parts = [
        '<svg role="img" aria-label="Giri e temperatura olio nel tempo" viewBox="0 0 950 132" preserveAspectRatio="none">'
    ]
    for y in (1, 33, 65, 97, 129):
        parts.append(f'<path d="M0 {y}h950" stroke="#1b2c3d"/>')
    for a, b in holes:
        parts.append(
            f'<rect x="{x(a):.2f}" width="{max(1, x(b) - x(a)):.2f}" height="132" fill="#ffb452" opacity=".45"/>'
        )
    for key, limit, color in (("rpm", 8000, "#35d6fb"), ("oil", 160, "#a2e8a4")):
        points = {}

        def flush():
            if points:
                path = " ".join(
                    f"{i},{130 - 128 * min(1, max(0, v / limit)):.1f}"
                    for i, v in points.items()
                )
                parts.append(
                    f'<polyline points="{path}" fill="none" stroke="{color}" stroke-width="2" vector-effect="non-scaling-stroke"/>'
                )
                points.clear()

        previous = origin
        for row in rows:
            value = getattr(row, key)
            if value is None or row.ms - previous > 1500:
                flush()
            if value is not None:
                i = int(x(row.ms))
                points[i] = max(value, points.get(i, value))
            previous = row.ms
        flush()
    return "".join(parts) + "</svg>"


def preceding(group, sessions):
    return [s for s in sessions if 1 <= (group.day - s.day).days <= 30]


def peaks(rows):
    # These are repeated counter snapshots, never additive event counts.
    return [
        max(
            (
                v
                for row in rows
                if (v := row.misfires[i]) is not None
                and v.is_integer()
                and 0 <= v <= 65535
            ),
            default=None,
        )
        for i in range(6)
    ]


def trim(rows, key):
    factors = [
        v
        for row in rows
        if row.rpm
        and row.rpm > 0
        and (v := getattr(row, key)) is not None
        and 0 < v <= 2.01
    ]
    return fmt((median(factors) - 1) * 100, 1) if factors else "—"


def bands(rows):
    groups = defaultdict(list)
    for row in rows:
        if row.rpm and row.rpm > 0 and row.oil is not None:
            groups[(int(row.rpm // 500) * 500, int(row.oil // 10) * 10)].append(row)
    return groups


def pair_summary(rows, actual, target):
    pairs = [
        (getattr(r, actual), getattr(r, target))
        for r in rows
        if getattr(r, actual) is not None and getattr(r, target) is not None
    ]
    if not pairs:
        return "—"
    return " / ".join(fmt(median(values), 2) for values in zip(*pairs))


def comparison(group, sessions, binned):
    earlier = preceding(group, sessions)
    days = len({s.day for s in earlier})
    history = [r for s in earlier for r in s.rows]
    current = group.rows

    def cells(label, a, b):
        return f"<tr><th>{label}</th><td>{a}</td><td>{b}</td></tr>"

    lines = [
        cells(label, trim(current, key), trim(history, key))
        for label, key in [("STFT · %", "stft"), ("LTFT · %", "ltft")]
    ]
    # Select the best-covered band in this session for each signal.
    for title, key, target in [
        ("Turbo", "boost", "boost_target"),
        ("Pressione olio", "pressure", "pressure_target"),
    ]:

        def valid(rows):
            return [
                r
                for r in rows
                if getattr(r, key) is not None and (getattr(r, target) or 0) > 0
            ]

        groups = {k: valid(rows) for k, rows in binned[id(group)].items()}
        best = max(groups, key=lambda k: len(groups[k]), default=None)
        if best is None or not groups[best]:
            lines.append(cells(title, "—", "—"))
            continue
        rpm, oil = best
        now = groups[best]
        past = valid(r for s in earlier for r in binned[id(s)].get(best, []))

        def reading(rows):
            return (
                pair_summary(rows, key, target)
                + f"<small>{fmt(len(rows))} camp.</small>"
            )

        lines.append(
            cells(
                f"{title} · bar<small>{rpm}–{rpm + 499} rpm · {oil}–{oil + 9} °C</small>",
                reading(now),
                reading(past),
            )
        )
    now_peaks, past_peaks = peaks(current), peaks(history)
    for i, (a, b) in enumerate(zip(now_peaks, past_peaks), 1):
        lines.append(cells(f"Misfire · C{i}", fmt(a), fmt(b)))
    return f"""<h2>Confronto motore</h2>
<p>Nei 30 giorni precedenti sono presenti dati per {days} {"giorno" if days == 1 else "giorni"}. Le correzioni carburazione sono mediane a motore acceso. Per i misfire compare il massimo del contatore di ogni cilindro.</p>
<p>Pressioni in bar, mediana reale / richiesta nella fascia di giri e temperatura olio più campionata della sessione con richiesta positiva. Il carico può variare.</p>
<table><thead><tr><th>Parametro</th><th>Sessione</th><th>30 gg prima</th></tr></thead>
<tbody>{"".join(lines)}</tbody></table>"""


def session_html(group, index, sessions, binned):
    rows = group.rows
    holes = gaps(rows)
    lost = sum(b - a for a, b in holes)
    span = rows[-1].ms - rows[0].ms
    connected = sum(row.dme and row.egs for row in rows)
    codes = sorted({code for row in rows if row.codes for code in row.codes.split(";")})
    dtc = " · ".join(codes) or (
        "Nessun codice letto"
        if any(row.codes == "" for row in rows)
        else "Non disponibile"
    )
    clock = group.clock.strftime("%H:%M") if group.clock else "Ora incerta"
    metrics = []
    for key, title, unit, decimals in (
        ("rpm", "Regime", "rpm", 0),
        ("oil", "Olio", "°C", 0),
        ("atf", "Cambio", "°C", 0),
        ("boost", "Turbo", "bar", 2),
        ("batt", "Batteria", "V", 1),
    ):
        high = max(
            (v for row in rows if (v := getattr(row, key)) is not None), default=None
        )
        metrics.append(
            f"<span>{title}<b>{fmt(high, decimals)} <small>{unit}</small></b></span>"
        )
    pauses = " · ".join(
        f"+{fmt((a - rows[0].ms) / 1000, 1)} s ({fmt((b - a) / 1000, 1)} s)"
        for a, b in holes
    )
    return f"""<details {"open" if index == 0 else ""}>
<summary><strong>{group.day:%d/%m/%Y} <em>{clock}</em></strong><span>{duration(span)}</span>
<span class="{"warn" if holes else ""}">{fmt(lost / 1000, 1)} s di vuoti</span>
<span class="{"warn" if codes else ""}">{dtc}</span></summary>
<section><div class="legend"><span>Regime · 0–8.000 rpm</span><span>Olio · 0–160 °C</span><span>Vuoti oltre 1,5 s</span></div>
{trace(rows, holes)}
<div class="axis"><span>0′</span><span>{duration(span // 2)}</span><span>{duration(span)}</span></div>
<h2>Massimi registrati</h2><div class="metrics">{"".join(metrics)}</div>
<p>{group.files} CSV &nbsp; / &nbsp; {fmt(len(rows))} campioni &nbsp; / &nbsp; DME + EGS disponibili in {fmt(connected)} campioni</p>
{f'<p class="warn">Inizio e durata dei vuoti &nbsp; {pauses}</p>' if holes else ""}
{comparison(group, sessions, binned)}</section></details>"""


def render(sessions, quality):
    count = sum(len(s.rows) for s in sessions)
    binned = {id(s): bands(s.rows) for s in sessions}
    body = "".join(session_html(s, i, sessions, binned) for i, s in enumerate(sessions))
    return f"""<!doctype html><html lang="it"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>F10 · Registro viaggi</title><style>{STYLE}</style>
<main><header>BMW F10 &nbsp; / &nbsp; JLY TELEMETRY</header>
<h1>Registro viaggi</h1>
<p>{len(sessions)} sessioni &nbsp; / &nbsp; {quality["files"]} CSV &nbsp; / &nbsp; {fmt(count)} campioni</p>
<p>Date delle cartelle di importazione. Orari indicativi del quadro. Le sessioni sono ricostruite e possono coprire solo parte di un viaggio.</p>
<h2>Data e ora · Durata · Vuoti · Codici DME osservati</h2>{body}
<footer>Controllo importazione &nbsp; / &nbsp; {quality["empty"]} CSV vuoti · {quality["unsupported"]} non supportati · {quality["bad"]} righe scartate · {quality["replayed"]} duplicati rimossi · {quality["reset"]} salti di orologio<br>
I grafici mostrano il massimo per intervallo entro la scala indicata. I codici sono quelli registrati nel periodo, senza indicazione dello stato attuale del veicolo.</footer></main></html>"""


STYLE = """
*{box-sizing:border-box}body{margin:0;background:#05090e;color:#eef6ff;font:16px/1.5 system-ui,sans-serif;font-variant-numeric:tabular-nums}
main{width:min(94%,1060px);margin:4vw auto}header,h2{font:600 12px/1.6 monospace;letter-spacing:.13em;color:#35d6fb}
header:before{content:'';display:inline-block;width:38px;height:12px;background:linear-gradient(90deg,#009fe3 33%,#2851af 33% 66%,#e31c45 66%);transform:skew(-22deg);margin-right:12px}
h1{font-size:clamp(34px,5vw,62px);letter-spacing:-.05em;line-height:1;margin:24px 0 0}
p,footer,small,.axis{color:#a1b5c9}h2{margin:32px 0 12px;text-transform:uppercase}
details{border-top:1px solid #223140}details[open]{background:#0b141f}
summary{cursor:pointer;display:grid;grid-template-columns:2fr 1fr 1.4fr 2fr 20px;align-items:center;padding:20px;gap:8px;overflow-wrap:anywhere}
summary:hover{background:#122231}summary:after{content:'+';color:#35d6fb;font:22px monospace}details[open] summary:after{content:'−'}
em{font-style:normal;color:#a1b5c9;margin-left:6px}section{padding:0 20px 12px}svg{display:block;width:100%;height:160px}
.legend,.axis,.metrics{display:flex;flex-wrap:wrap;justify-content:space-between;gap:12px;font-size:13px}
.legend{justify-content:flex-start;color:#35d6fb;padding:12px 0}.legend span:nth-child(2){color:#a2e8a4}.legend span:last-child,.warn{color:#ffbd6e}
.metrics span{color:#a1b5c9}.metrics b{display:block;color:white;font-size:24px}small{font-size:13px}
table{width:100%;border-collapse:collapse;font-size:clamp(12px,2.4vw,16px);text-align:right}td,th{padding:8px 3px;border-top:1px solid #223140}th:first-child{text-align:left}th{font-weight:500;color:#a1b5c9}table small{display:block;font-size:.82em}td:first-of-type{color:#35d6fb}
footer,section p{font-size:13px}footer{margin-top:30px}
@media(max-width:720px){summary{grid-template-columns:1.5fr 1fr 16px;padding:14px 8px;font-size:14px}summary:after{grid-column:3;grid-row:1}section{padding:0 10px 10px}.metrics span{min-width:28%}.metrics b{font-size:19px}svg{height:115px}em{display:block;margin:0}}
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.output.suffix.lower() != ".html":
        parser.error("output must be an .html file")
    sessions, quality = load(args.archive)
    if not sessions:
        parser.error(f"No valid samples ({dict(quality)})")
    html = render(sessions, quality)
    with NamedTemporaryFile(
        "w", dir=args.output.parent, encoding="utf-8", delete=False
    ) as out:
        try:
            out.write(html)
            out.close()
            os.replace(out.name, args.output)
        finally:
            Path(out.name).unlink(missing_ok=True)
    print(
        f"{len(sessions)} sessions, {sum(len(s.rows) for s in sessions)} samples, {dict(quality)}"
    )


if __name__ == "__main__":
    main()
