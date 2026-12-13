# SPDX-License-Identifier: GPL-3.0-or-later
"""Run with python3 tools/trips_test.py."""

from pathlib import Path
from datetime import timedelta
import tempfile
import unittest

import trips


class ReportTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.day = self.root / "2026-01-02"
        self.day.mkdir()

    def csv(self, name, *times, odo=12):
        path = self.day / f"f10_20280201_{name}.csv"
        path.write_text(
            "ts_ms,dme_ok,egs_ok,rpm,oil_temp_c,odo_km,dme_dtc_cnt,dme_dtc\n"
            + "".join(f"{t},1,1,1400,55,{odo},1,1234AF\n" for t in times)
        )
        return path

    def test_out_of_order_replay_and_gap(self):
        self.csv("090001", 1000, 1100)
        self.csv("090008", 8050, 8100)
        self.csv("090010", 1100, 1150, 8000)
        sessions, quality = trips.load(self.root)
        self.assertEqual(len(sessions), 1)
        self.assertEqual(quality["replayed"], 1)
        rows = sessions[0].rows
        self.assertEqual([x.ms for x in rows], [1000, 1100, 1150, 8000, 8050, 8100])
        self.assertEqual(trips.gaps(rows), [(1150, 8000)])
        self.assertIn("1234AF", trips.render(sessions, quality))

    def test_separate_boot_reset_and_unknown_names(self):
        self.csv("090001", 1000, 1100)
        self.csv("110001", 1000, 1100, 200, 300)
        self.csv("090002", 2000, 2200, odo=27)
        self.csv("130000", 30).rename(self.day / "f10_sess_30.csv")
        self.assertEqual(len(trips.load(self.root)[0]), 5)

    def test_clock_resets_without_odometer_change(self):
        self.csv("090030", 30000, 30100)
        self.csv("090031", 22000, 22100)
        self.assertEqual(len(trips.load(self.root)[0]), 2)

    def test_engine_comparison_and_rolling_window(self):
        p = self.csv("090001")
        p.write_text(
            "ts_ms,dme_ok,egs_ok,rpm,oil_temp_c,misf_c1,misf_c2,boost_bar,boost_tgt_bar,oil_press_bar,oil_press_tgt_bar,stft,ltft\n"
            "1000,1,1,1500,60,0,3,0.3,0.5,2.1,2.0,1.05,0.98\n"
            "1100,1,1,1510,61,1,3,0.4,0.6,2.3,2.0,1.03,0.98\n"
            "1200,0,1,1540,62,7,9,0.8,0.2,2.9,1.0,1.10,1.03\n"
        )
        group = trips.load(self.root)[0][0]
        self.assertEqual(trips.peaks(group.rows), [1, 3, None, None, None, None])
        bins = trips.bands(group.rows)
        self.assertEqual(list(bins), [(1500, 60)])
        self.assertEqual(
            trips.pair_summary(bins[(1500, 60)], "boost", "boost_target"), "0,35 / 0,55"
        )
        self.assertEqual(
            trips.pair_summary(bins[(1500, 60)], "pressure", "pressure_target"),
            "2,20 / 2,00",
        )
        self.assertEqual(trips.trim(group.rows, "stft"), "4,0")
        self.assertEqual(trips.trim(group.rows, "ltft"), "-2,0")
        history = [
            trips.Session(group.day - timedelta(days=d), None, group.rows)
            for d in [0, 1, 30, 31]
        ]
        self.assertEqual(trips.preceding(group, history), history[1:3])
        self.assertIn("2 giorni", trips.render([group, *history], trips.Counter()))

    def test_legacy_held_peak_and_partial_angles(self):
        data = dict(ts_ms="10", dme_ok="1", egs_ok="0", rpm="2400", corr_c6="-6")
        data.update({f"tim_c{i}": "5" for i in range(1, 7)})
        self.assertEqual(trips.sample(data, []).corr, (0,) * 6)
        data["tim_c6"] = "1.5"
        self.assertEqual(trips.sample(data, []).corr[-1], -3.5)
        del data["tim_c2"]
        self.assertEqual(trips.sample(data, []).corr, (None,) * 6)

    def test_ages_and_auxiliary(self):
        data = dict(
            ts_ms="10",
            dme_ok="1",
            egs_ok="0",
            rpm="2400",
            rpm_age_ms="201",
            boost_bar="0.5",
            boost_pre_age_ms="0",
            ambient_age_ms="0",
            boost_delta_bar="",
            ibs_current_a="-4.2",
            ibs_current_age_ms="8000",
            wpump_current_a="12",
            wpump_current_age_ms="-1",
        )
        row = trips.sample(data, [])
        self.assertIsNone(row.rpm)
        self.assertIsNone(row.boost)
        html = trips.auxiliary_html([row])
        self.assertIn("-4,2", html)
        # An expected channel without valid readings stays visible.
        self.assertIn("Assorbimento pompa · A</th><td>—</td><td>—</td><td>0</td>", html)
        data["dme_ok"] = "0"
        self.assertEqual(trips.auxiliary_html([trips.sample(data, [])]).count("—"), 8)
        for key in [k for k in data if k.startswith(("ibs_", "wpump_"))]:
            del data[key]
        self.assertEqual(trips.auxiliary_html([trips.sample(data, [])]), "")

    def test_persistent_change_coverage_and_no_future_days(self):
        row = trips.sample(
            dict(
                ts_ms="100",
                dme_ok="1",
                egs_ok="0",
                rpm="2400",
                oil_temp_c="94",
                pedal_pct="20",
            ),
            [],
        )
        start = trips.date(2026, 1, 1)

        def session(i, factor, n=30):
            return trips.Session(
                start + timedelta(days=i),
                None,
                [row._replace(ms=j * 1000, stft=factor) for j in range(n)],
            )

        baseline = [session(i, 1) for i in range(3)]
        recent = baseline + [session(3, 1.05), session(4, 1.07)]
        self.assertTrue(trips.trends(recent)[0][-1])
        self.assertFalse(trips.trends(recent[:-1] + [session(4, 1)])[0][-1])
        self.assertFalse(trips.trends(recent[:-1] + [session(4, 1.07, 29)]))
        self.assertFalse(trips.trends(recent[:-1] + [session(31, 1.07)]))
        self.assertEqual(trips.trends(recent)[0][3], 3)
        # Exactly 3 points is not beyond the limit, in either direction.
        for edge, beyond in ((1.03, 1.0301), (0.97, 0.9699)):
            exact = baseline + [session(3, edge), session(4, edge)]
            self.assertFalse(trips.trends(exact)[0][-1])
            over = baseline + [session(3, beyond), session(4, beyond)]
            self.assertTrue(trips.trends(over)[0][-1])

        # A smaller boost error is an improvement, a larger one is flagged.
        def boost(i, error):
            s = session(i, 1)
            s.rows = [r._replace(boost=1 - error, boost_target=1.0) for r in s.rows]
            return s

        def turbo(a, b):
            data = [boost(i, 0.3) for i in range(3)] + [boost(3, a), boost(4, b)]
            return [t for t in trips.trends(data) if t[0] == "Turbo"][0][-1]

        self.assertFalse(turbo(0.05, 0.05))
        self.assertTrue(turbo(0.45, 0.45))

    def test_truncated_legacy_and_invalid_values(self):
        self.csv("090003")
        p = self.csv("090001")
        p.write_text(
            "ts_ms,dme_ok,egs_ok,rpm,oil_temp_c\n1000,0,0,1200,nan\n1100,1,1,inf,60\n1200,1"
        )
        sessions, quality = trips.load(self.root)
        self.assertEqual(quality["empty"], 1)
        self.assertEqual(quality["bad"], 1)
        self.assertIsNone(sessions[0].rows[0].rpm)
        self.assertIsNone(sessions[0].rows[1].rpm)
        self.assertIn("Non disponibile", trips.render(sessions, quality))


if __name__ == "__main__":
    unittest.main()
