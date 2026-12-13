# SPDX-License-Identifier: GPL-3.0-or-later
"""Run with python3 tools/events_test.py."""

import unittest

import events
import trips


def row(ms, modern=False, **changes):
    data = dict(
        ts_ms=str(ms),
        dme_ok="1",
        egs_ok="0",
        rpm="3200",
        pedal_pct="95",
        throttle_pct="91",
        boost_bar="0.8",
        boost_tgt_bar="1",
    )
    # Instantaneous angles: the offset from the best cylinder is the signal.
    angles = {n: -3.0 if n == 4 else 0.0 for n in range(1, 7)}
    for key in [k for k in changes if k.startswith("corr_c")]:
        angles[int(key[-1])] = float(changes.pop(key))
    for n, offset in angles.items():
        data[f"tim_c{n}"] = str(5 + offset)
    if modern:
        for name in (
            "rpm",
            "pedal",
            "throttle",
            "boost_pre",
            "boost_tgt",
            "ambient",
            *(f"timing_c{n}" for n in range(1, 7)),
        ):
            data[f"{name}_age_ms"] = "10"
    data.update(changes)
    return trips.sample(data, list(data.values()))


class EventTest(unittest.TestCase):
    def test_exact_thresholds_and_full_duration(self):
        rows = [row(i * 100) for i in range(10)]
        self.assertEqual(events.event_stats(rows), (1, 500, 1, 900))
        self.assertEqual(events.event_stats(rows[:-1]).boost_count, 0)
        self.assertEqual(events.event_stats(rows[:5]).timing_count, 0)
        html = events.events_html(rows)
        self.assertIn("C4", html)
        self.assertIn("−0,20", html)
        self.assertIn("senza età", html)

    def test_split_gap_offline_and_transients(self):
        for bad in (
            dict(dme_ok="0"),
            dict(rpm="nan"),
            dict(throttle_pct="10"),
            dict(pedal_pct=""),
            dict(pedal_pct="150"),
        ):
            rows = [row(i * 100, **(bad if i == 4 else {})) for i in range(10)]
            self.assertEqual(events.event_stats(rows), (0, 0, 0, 700))
        rows = [row(i * 100 + (500 if i > 4 else 0)) for i in range(10)]
        self.assertEqual(events.event_stats(rows), (0, 0, 0, 800))
        for key, value in (
            ("boost_tgt_bar", "0.5"),
            ("pedal_pct", "70"),
            ("throttle_pct", "70"),
            ("boost_bar", "1.3"),
        ):
            rows = [row(i * 100, **({key: value} if i == 5 else {})) for i in range(10)]
            self.assertEqual(events.event_stats(rows).boost_count, 0)

    def test_each_cylinder_and_direction(self):
        rows = [
            row(i * 100, corr_c1="-4", boost_bar="0.6" if i < 10 else "1.3")
            for i in range(16)
        ]
        self.assertEqual(events.event_stats(rows), (2, 1100, 2, 1500))
        self.assertIn(
            "C1 1 · C2 0 · C3 0 · C4 1 · C5 0 · C6 0", events.events_html(rows)
        )
        self.assertIn("+0,30", events.events_html(rows))

    def test_stale_and_unavailable_channels(self):
        for age in ("-1", "201", "nan", ""):
            rows = [row(i * 100, True, timing_c2_age_ms=age) for i in range(10)]
            self.assertEqual(events.event_stats(rows), (1, 500, 0, 0))
            rows = [row(i * 100, True, boost_pre_age_ms=age) for i in range(10)]
            self.assertEqual(events.event_stats(rows), (0, 0, 1, 900))
        self.assertEqual(events.event_stats([]), (0, 0, 0, 0))

    def test_context_stops_at_missing_samples_and_output_bounded(self):
        rows = [row(0, rpm="5800"), row(100, dme_ok="0")]
        rows.extend(
            row(200 + i * 100, corr_c4="0" if i < 3 or i > 9 else "-4", boost_bar="1")
            for i in range(14)
        )
        rows.extend([row(1600, dme_ok="0"), row(1700, rpm="5900")])
        html = events.events_html(rows)
        self.assertIn("Prima", html)
        self.assertIn("Dopo", html)
        self.assertNotIn("5800", html)
        self.assertNotIn("5900", html)
        rows = [
            row(i * 100, corr_c4="0" if i % 10 == 0 else "-4", boost_bar="1")
            for i in range(200)
        ]
        self.assertEqual(events.event_stats(rows).timing_count, 20)
        self.assertEqual(events.events_html(rows).count("<details>"), 8)

    def test_held_correction_is_not_an_event(self):
        # A held corr_cN peak with six equal angles is not a retard.
        held = {f"tim_c{n}": "5" for n in range(1, 7)}
        rows = [row(i * 100, **held) for i in range(10)]
        for r in rows:
            self.assertEqual(r.corr, (0,) * 6)
        self.assertEqual(events.event_stats(rows)[2:], (0, 900))
        # Corrections alone, without the six angles, are never evaluated.
        data = dict(ts_ms="0", dme_ok="1", egs_ok="0", rpm="3200")
        data.update({f"corr_c{n}": "-6" for n in range(1, 7)})
        self.assertEqual(trips.sample(data, []).corr, (None,) * 6)


if __name__ == "__main__":
    unittest.main()
