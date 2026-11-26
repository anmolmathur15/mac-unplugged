# Offline interval analytics

`interval_analytics.py` reads a CSV with exactly these required columns:

```text
session_id,elapsed_seconds,start_watts,end_watts
```

It emits a UTF-8 JSON array sorted by `session_id`, with one object per session found in the input. `measured_seconds` sums only rows whose duration is finite and in `(0, 90]` and whose two watt readings are finite. `discharge_wh` sums the trapezoidal integral of the discharge portions of those intervals: `((max(0, -start_watts) + max(0, -end_watts)) / 2) * seconds / 3600`. `average_discharge_watts` is discharge watt-hours divided by valid measured hours, or JSON `null` if a session has no valid intervals. Sessions with rows but no valid intervals remain in the report with zero seconds, zero watt-hours, and a null average.

Run with PySpark installed:

```sh
python3 analytics/interval_analytics.py fixtures/intervals.csv /tmp/session-report.json
```

The shared fixture is `fixtures/intervals.csv`; its checked-in expected report is `fixtures/session-report.json`. Run its test with:

```sh
python3 -m unittest discover -s analytics -p 'test_*.py'
```
