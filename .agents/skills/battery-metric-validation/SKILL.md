---
name: battery-metric-validation
description: Validate mac-unplugged battery measurements, estimates and cross-language unit or formula changes.
---

# battery metric validation

Use paths relative to the repository root.

1. Find the metric in docs/metrics.md. Trace Telemetry.swift → Models.swift → SessionStore.swift → Tracker.swift → view, export and any consumers. Record provenance, sign, cadence, precision, hardware gates and invalid values at each boundary.
2. Derive a worked example without using production code. For −10 to +10 W over 60 s the existing endpoint-clipped discharge is 1/12 Wh. Check zero, negative, 90 and 91 seconds, nonfinite or missing endpoints, and resets. Test unsigned representations of negative current for collector changes.
3. Exercise XCTest and compare fixtures/intervals.csv to fixtures/session-report.json via scripts/check-full.sh. Trace reporting/server.ts separately because it has independent inputs. For unsupported telemetry, demand an unavailable presentation.
4. Return a units table, hand-derived and observed results, uncovered hardware and discrepancies. If consumers diverge, isolate the first divergent stage and keep the original oracle until the specification is settled.
