import sqlite3
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
QUERY_NAMES = ("Avg. Headway", "Avg. Wait Time", "Excess Wait Time")
HEADWAY_GAPS = ([60, 60], [120, 120], [180, 180], [240, 240], [120, 360])
EXPECTED_KPIS = {
    "Avg. Headway": ("4.0 mins", "+1.5 mins"),
    "Avg. Wait Time": ("2.5 mins", "+1.3 mins"),
    "Excess Wait Time": ("0.5 mins", "+0.5 mins"),
}


class KpiQueryTests(unittest.TestCase):
    def setUp(self):
        self.connection = sqlite3.connect(":memory:")
        self.connection.execute(
            """
            CREATE TABLE arrivals (
                device_query_time TEXT,
                time_to_station INTEGER,
                station TEXT,
                direction TEXT
            )
            """
        )

    def tearDown(self):
        self.connection.close()

    def add_snapshot(self, query_time, gaps):
        if gaps is None:
            times_to_station = [None]
        else:
            times_to_station = [100]
            for gap in gaps:
                times_to_station.append(times_to_station[-1] + gap)

        self.connection.executemany(
            """
            INSERT INTO arrivals (
                device_query_time,
                time_to_station,
                station,
                direction
            )
            VALUES (?, ?, 'FBY', 'outbound')
            """,
            [(query_time, time_to_station) for time_to_station in times_to_station],
        )

    def add_history(self):
        for day, gaps in enumerate(HEADWAY_GAPS, start=1):
            self.add_snapshot(f"2026-12-0{day} 08:00:00+00:00", gaps)

    def run_query(self, query_name):
        sql = (ROOT / "queries" / query_name).read_text(encoding="utf-8")
        rows = self.connection.execute(sql).fetchall()
        self.assertEqual([row[0] for row in rows], list(QUERY_NAMES))
        return {name: (value, delta) for name, value, delta in rows}

    def test_now_query_calculates_current_kpis_and_deltas(self):
        self.add_history()

        self.assertEqual(self.run_query("now.sql"), EXPECTED_KPIS)

    def test_day_query_calculates_daily_kpis_and_deltas(self):
        self.add_history()

        self.assertEqual(self.run_query("day.sql"), EXPECTED_KPIS)

    def test_day_query_excludes_snapshots_without_enough_arrivals(self):
        self.add_history()
        self.add_snapshot("2026-12-05 09:00:00+00:00", None)

        self.assertEqual(self.run_query("day.sql"), EXPECTED_KPIS)

    def test_missing_current_kpis_are_reported_as_delay_likely(self):
        self.add_history()
        self.add_snapshot("2026-12-06 08:00:00+00:00", None)

        expected = {
            name: ("N/A mins", "Delay likely")
            for name in QUERY_NAMES
        }
        for query_name in ("now.sql", "day.sql"):
            with self.subTest(query=query_name):
                self.assertEqual(self.run_query(query_name), expected)


if __name__ == "__main__":
    unittest.main()
