# ADR 0002 · Connected history alongside v1

**Accepted for M1 · 2026-12-11** by the lead after architecture and database review.

## Observation and continuity

Use PowerSource.external, .battery or .unknown and an independent optional charging flag. Prefer an explicit registry connection, then a recognized IOPS state. Never derive either flag from watts. A false external charging flag means observed noncharging, including holds and full batteries. Its cause is unknown.

Exactly one segment may be active. A known observation starts a lowercase UUID. Continue only on the same known source with finite spacing in (0, 90] seconds. On a switch or invalid spacing close at the last committed sample and start anew. Unknown source, invalid observation, missing battery, sleep or termination close without an endpoint. Missing watts and changes of charging flag keep the ID. Compare wall and monotonic elapsed time for live discontinuities. Never interpolate across interruption or invent a missed disconnect.

## Persistence and readers

Keep user_version 1. A version bump would reject older apps and the strict Node reader. Add connected_sessions and connected_samples with nullable charging and watts, indexed by session and time, to the same database. Legacy samples and processes remain in place. Never backfill legacy unlinked rows. Only the original discharge API feeds comparisons and CSV. Older writers ignore the extension and cannot add connected history. Never use two writers.

Check version before WAL. Install tables and recover abandoned IDs of both kinds at their last observation (or start) in one immediate transaction. Roll back failed DDL and retry on reopen. Never downgrade by editing the version or deleting history. Recover from a consistent backup with writers stopped if damaged. Update active state only on commit. Preserve exact retry of a rolled-back discharge sample. A lost write or failed closure must break continuity before accepting a later sample.

## Coordination and proof

A main-actor Tracker serializes the store. Off-actor acquisition returns values only. Discard stale generations and service pending wake captures. Keep an immutable ConnectedSnapshot with session, ordered BatterySample values and DirectionalSummary. Select by stable ID and reset interval selection on identity change. Count matching charging flags independently of watts. For finite power pairs clip each endpoint per direction, integrate trapezoids and divide net Wh by measured hours. Coverage uses the explicit window including any holes. See [metrics](../metrics.md).

Implement domain, persistence and SwiftUI independently, then integrate tracker, synthetic scenarios, regression tests and old-reader checks. Exercise [acceptance vectors](../milestones/M1.md), failed writes, repeated recovery, UI and review before handoff. No new polling, process collection on AC, alerts or forecasts.
