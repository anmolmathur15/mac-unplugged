#!/usr/bin/env python3
"""Offline PySpark aggregation of battery discharge intervals."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any

from pyspark.sql import SparkSession, functions as F


INPUT_COLUMNS = ("session_id", "elapsed_seconds", "start_watts", "end_watts")


def aggregate(input_csv: str | Path, spark: SparkSession) -> list[dict[str, Any]]:
    """Return one deterministic summary per session_id present in the CSV."""
    raw = spark.read.option("header", True).option("mode", "PERMISSIVE").csv(str(input_csv))
    if tuple(raw.columns) != INPUT_COLUMNS:
        raise ValueError(f"input CSV columns must be exactly: {', '.join(INPUT_COLUMNS)}")

    # Keep the casts tolerant of malformed numeric cells on Spark versions where
    # ANSI casts raise by disabling ANSI mode on this dedicated local session.
    data = raw.select(
        F.col("session_id").cast("string").alias("session_id"),
        F.col("elapsed_seconds").cast("double").alias("elapsed_seconds"),
        F.col("start_watts").cast("double").alias("start_watts"),
        F.col("end_watts").cast("double").alias("end_watts"),
    )

    def finite(column):
        return column.isNotNull() & ~F.isnan(column) & (F.abs(column) < F.lit(float("inf")))

    valid = (
        finite(F.col("elapsed_seconds"))
        & (F.col("elapsed_seconds") > 0)
        & (F.col("elapsed_seconds") <= 90)
        & finite(F.col("start_watts"))
        & finite(F.col("end_watts"))
    )
    start_discharge = F.greatest(F.lit(0.0), -F.col("start_watts"))
    end_discharge = F.greatest(F.lit(0.0), -F.col("end_watts"))
    interval_wh = (start_discharge + end_discharge) * F.col("elapsed_seconds") / F.lit(7200.0)

    grouped = (
        data.withColumn("is_valid", valid)
        .withColumn("valid_seconds", F.when(F.col("is_valid"), F.col("elapsed_seconds")).otherwise(0.0))
        .withColumn("valid_wh", F.when(F.col("is_valid"), interval_wh).otherwise(0.0))
        .groupBy("session_id")
        .agg(
            F.sum("valid_seconds").alias("measured_seconds"),
            F.sum("valid_wh").alias("discharge_wh"),
        )
        .withColumn(
            "average_discharge_watts",
            F.when(
                F.col("measured_seconds") > 0,
                F.col("discharge_wh") * F.lit(3600.0) / F.col("measured_seconds"),
            ).otherwise(F.lit(None).cast("double")),
        )
        .orderBy(F.col("session_id").asc_nulls_first())
    )

    results = []
    for row in grouped.collect():
        results.append(
            {
                "session_id": row["session_id"],
                "measured_seconds": _clean_number(row["measured_seconds"]),
                "discharge_wh": _clean_number(row["discharge_wh"]),
                "average_discharge_watts": _clean_number(row["average_discharge_watts"]),
            }
        )
    return results


def _clean_number(value: float | None) -> float | None:
    if value is None:
        return None
    number = float(value)
    return 0.0 if number == 0 else number


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input_csv", type=Path)
    parser.add_argument("output_json", type=Path)
    args = parser.parse_args()

    spark = (
        SparkSession.builder.master("local[1]")
        .appName("battery-interval-analytics")
        .config("spark.ui.enabled", "false")
        .config("spark.sql.ansi.enabled", "false")
        .getOrCreate()
    )
    spark.sparkContext.setLogLevel("ERROR")
    try:
        results = aggregate(args.input_csv, spark)
        args.output_json.parent.mkdir(parents=True, exist_ok=True)
        args.output_json.write_text(json.dumps(results, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    finally:
        spark.stop()


if __name__ == "__main__":
    main()
