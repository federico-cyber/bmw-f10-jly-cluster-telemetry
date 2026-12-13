# SPDX-License-Identifier: GPL-3.0-or-later
"""Review sustained deviations within one session. Input ages are filtered by trips.sample."""

from collections import Counter
from typing import NamedTuple


class Stats(NamedTuple):
    boost_count: int
    boost_ms: int
    timing_count: int
    timing_ms: int


class Event(NamedTuple):
    cylinder: int  # 0 = boost
    start: int
    end: int
    peak: int


def _connected(a, b):
    return 0 < b.ms - a.ms <= 250 and a.legacy == b.legacy


def _load(r):
    return (
        r.dme
        and r.rpm is not None
        and 1800 <= r.rpm <= 9000
        and r.pedal is not None
        and 50 <= r.pedal <= 100
        and r.throttle is not None
        and 50 <= r.throttle <= 100
    )


def _valid(r, cylinder):
    if cylinder:
        return len(r.corr) == 6 and all(v is not None and -15 <= v <= 0 for v in r.corr)
    return r.boost is not None and r.boost_target is not None


def _stable(rows, left, right):
    # Include the sample just before the 400 ms boundary, even at uneven rates.
    if rows[right].ms - rows[left].ms < 400:
        return False
    window = rows[left : right + 1]
    for key, limit in (("pedal", 10), ("throttle", 10), ("boost_target", 0.1)):
        values = [getattr(row, key) for row in window]
        if max(values) - min(values) > limit + 1e-9:
            return False
    return True


def _value(r, cylinder):
    if cylinder:
        return r.corr[cylinder - 1]
    return round(r.boost - r.boost_target, 6)


def _scan(rows):
    # Active runs use sample indices. A change of sign splits a boost episode.
    events = []
    active = {}
    elapsed = [0, 0]
    previous = [False, False]
    left = 0

    def finish(cylinder):
        start, end, peak = active.pop(cylinder)
        if rows[end].ms - rows[start].ms >= 500:
            events.append(Event(cylinder, start, end, peak))

    for i, row in enumerate(rows):
        if not i or not _connected(rows[i - 1], row):
            for cylinder in list(active):
                finish(cylinder)
            previous = [False, False]
            left = i

        load = _load(row)
        if not load or not _valid(row, 0) or row.boost_target < 0.30:
            left = i + 1
            boost = False
        else:
            while left < i and row.ms - rows[left + 1].ms >= 400:
                left += 1
            boost = _stable(rows, left, i)
        timing = load and _valid(row, 1)
        for k, valid in enumerate((boost, timing)):
            if valid and previous[k]:
                elapsed[k] += row.ms - rows[i - 1].ms
            previous[k] = valid

        if not (active or boost or timing):
            continue
        for c in range(7):
            valid = timing if c else boost
            value = _value(row, c) if valid else 0
            hit = value <= -3 if c else abs(value) >= 0.20
            if c in active:
                start, end, peak = active[c]
                if not hit or value * _value(rows[end], c) < 0:
                    finish(c)
                else:
                    if abs(value) > abs(_value(rows[peak], c)):
                        peak = i
                    active[c] = start, i, peak
            if hit and c not in active:
                active[c] = i, i, i

    for c in list(active):
        finish(c)
    n = sum(e.cylinder == 0 for e in events)
    return Stats(n, elapsed[0], len(events) - n, elapsed[1]), events


def event_stats(rows):
    """Sum per-session durations and counts separately before calculating rates."""
    return _scan(rows)[0]


def _context(rows, e, direction):
    """Find the farthest valid sample within 3 s without crossing an interruption."""
    edge = e.start if direction < 0 else e.end
    pos = edge
    while 0 <= pos + direction < len(rows):
        j = pos + direction
        r = rows[j]
        if (
            abs(r.ms - rows[edge].ms) > 3000
            or not _connected(rows[min(pos, j)], rows[max(pos, j)])
            or not r.dme
            or None in (r.rpm, r.pedal, r.throttle)
            or not _valid(r, e.cylinder)
        ):
            break
        pos = j
    return pos if pos != edge else None


def _fmt(number, signed=False):
    return (
        (f"{number:+.2f}" if signed else f"{number:.2f}")
        .replace(".", ",")
        .replace("-", "−")
    )


def _detail(rows, e):
    c = e.cylinder
    label = f"Anticipo C{c}" if c else "Turbo"
    unit = "°" if c else " bar"
    peak = _fmt(_value(rows[e.peak], c), True) + unit
    duration = _fmt((rows[e.end].ms - rows[e.start].ms) / 1000)
    start = _fmt((rows[e.start].ms - rows[0].ms) / 1000)
    lines = []
    for name, pos in (
        ("Prima", _context(rows, e, -1)),
        ("Inizio", e.start),
        ("Picco", e.peak),
        ("Fine", e.end),
        ("Dopo", _context(rows, e, 1)),
    ):
        if pos is None:
            continue
        r = rows[pos]
        t = _fmt((r.ms - rows[e.start].ms) / 1000, True)
        value = _fmt(_value(r, c), True) + unit
        if not c:
            value += f"<small>{_fmt(r.boost)} / {_fmt(r.boost_target)}</small>"
        lines.append(
            f"<tr><th>{name}<small>{t} s</small></th><td>{r.rpm:.0f}</td>"
            f"<td>{r.pedal:.0f} / {r.throttle:.0f}</td><td>{value}</td></tr>"
        )
    heading = "Δ anticipo" if c else "Δ turbo<small>reale / richiesta</small>"
    return f"""<details><summary><strong>{label}</strong><span>+{start} s</span>
<span>{duration} s</span><span class="warn">{peak}</span></summary>
<table><thead><tr><th>Fase</th><th>Giri/min</th><th>Pedale /<small>farfalla %</small></th>
<th>{heading}</th></tr></thead><tbody>{"".join(lines)}</tbody></table></details>"""


def events_html(rows):
    stats, events = _scan(rows)

    def metric(name, count, ms):
        value = str(count) if ms else "—"
        return f"<span>{name}<b>{value}</b>{_fmt(ms / 1000)} s valutabili</span>"

    parts = [
        "<h2>Eventi sotto carico</h2>",
        '<div class="metrics">',
        metric("Turbo", stats.boost_count, stats.boost_ms),
        metric("Anticipo · totale", stats.timing_count, stats.timing_ms),
        "</div>",
    ]
    if stats.timing_ms:
        counts = Counter(e.cylinder for e in events)
        parts.append(
            "<p>" + " · ".join(f"C{i} {counts[i]}" for i in range(1, 7)) + "</p>"
        )
    if any(r.legacy for r in rows):
        parts.append(
            '<p class="warn">Dati storici senza età delle misure. Gli eventi sono indicativi.</p>'
        )
    parts.append(
        "<p>Filtri esplorativi, senza diagnosi automatica. Da 1.800 giri/min con pedale e farfalla "
        "almeno al 50%. Intervallo massimo 0,25 s. Per almeno 0,50 s cerchiamo scarti turbo "
        "dello stesso segno di almeno 0,20 bar o un anticipo di almeno 3° inferiore al massimo "
        "dei sei cilindri. Ogni cilindro conta separatamente. Per il turbo servono almeno "
        "0,30 bar richiesti e 0,40 s stabili entro 0,10 bar e 10 punti di pedale e farfalla.</p>"
    )
    if events:
        parts.append(
            "<p>Sono elencati fino a 8 eventi. Apri una riga per confrontare i campioni fino a 3 s prima "
            "e dopo. L’inizio è relativo alla sessione e le fasi all’inizio dell’evento.</p>"
        )
        for e in sorted(events, key=lambda x: (x.start, x.cylinder))[:8]:
            parts.append(_detail(rows, e))
    return "".join(parts)
