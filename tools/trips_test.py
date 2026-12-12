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
