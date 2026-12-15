---
name: battery-performance-audit
description: Benchmark mac-unplugged sampling cost, responsiveness and energy regressions using matched local runs.
---

# battery performance audit

Use paths relative to the repository root.

1. Use docs/testing.md to match hardware, power, build type, duration and input size. Separate the synthetic demo (no collector) from a live collector with a private temporary store. Obtain scope for live profiling first.
2. Inspect Tracker.capture, health retries, synchronous refresh and SQL plans. Measure identical idle, dashboard and long-history windows. Compare launch, median and worst samples, CPU time, wakeups, RSS and database plus WAL growth.
3. Repeat each case at least three times. Report sample size, median, spread, baseline delta and missing instruments. Keep traces local. If conditions drift, label the run inconclusive and repeat. Never derive battery Wh from Energy Impact.
