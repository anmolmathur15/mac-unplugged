import json
import unittest
from pathlib import Path

from pyspark.sql import SparkSession

from interval_analytics import aggregate


ROOT = Path(__file__).resolve().parents[1]


class IntervalAnalyticsFixtureTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.spark = (
            SparkSession.builder.master("local[1]")
            .appName("battery-interval-fixture-test")
            .config("spark.ui.enabled", "false")
            .config("spark.sql.ansi.enabled", "false")
            .getOrCreate()
        )
        cls.spark.sparkContext.setLogLevel("ERROR")

    @classmethod
    def tearDownClass(cls):
        cls.spark.stop()

    def test_fixture_matches_golden_report(self):
        expected = json.loads((ROOT / "fixtures/session-report.json").read_text(encoding="utf-8"))
        actual = aggregate(ROOT / "fixtures/intervals.csv", self.spark)
        self.assertEqual([row["session_id"] for row in actual], ["alpha", "beta", "invalid_only"])
        self.assertEqual(len(actual), len(expected))
        for result, golden in zip(actual, expected):
            self.assertEqual(result["session_id"], golden["session_id"])
            for field in ("measured_seconds", "discharge_wh", "average_discharge_watts"):
                if golden[field] is None:
                    self.assertIsNone(result[field])
                else:
                    self.assertAlmostEqual(result[field], golden[field], places=12)


if __name__ == "__main__":
    unittest.main()
