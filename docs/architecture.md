# Architecture and compatibility

**Current implementation** · Swift 6 package, macOS 15+, local menu bar app. M1 adds connected history, M2 local reminders, and M3–M7 add telemetry insights, health, display/activity and sleep summaries, period reports, preferences and a floating monitor. M8 provides local retention controls and release preparation. The Node and PySpark consumers remain optional.

## Trace a reading

```text
IOKit power + registry ─► BatteryMonitor ──────────────┐
system_profiler ────────► dated OS health ────────────┤
CoreGraphics + NSWorkspace ─► display/app context ────┤
libproc + Mach ─► CBatteryProcess ─► process/CPU data ┤
                                                       ▼
NSWorkspace sleep ─► Tracker ─► SessionStore ─► SQLite v1 + additive context
                       │            │             │              │
                       │            │             │              └─ isolated read-only ReportReader
                       ▼            ▼             ▼                        │
              MenuBarExtra + Today/Usage/Performance/Health/Sleep/History ◄┘
                       │
                       └─ optional aggregate CSV / loopback Node / offline PySpark
```

| Responsibility | Entry point | Boundary |
|---|---|---|
| Lifecycle and presentation | [MacUnpluggedApp.swift](../Sources/MacUnplugged/MacUnpluggedApp.swift), [dashboard](../Sources/MacUnplugged/Dashboard.swift) | Window routing, menu, appearance, synthetic demo, observed system sleep and display notifications |
| Capture and context | [Tracker.swift](../Sources/MacUnplugged/Tracker.swift), [ActivitySampler](../Sources/MacUnplugged/ActivitySampler.swift) | Main actor coordinates committed battery samples. Display, idle and optional foreground app are separate endpoint observations |
| Acquisition | [Telemetry.swift](../Sources/BatteryCore/Telemetry.swift), [battery model](../Sources/BatteryCore/Models.swift), [C sampler](../Sources/CBatteryProcess/CBatteryProcess.c) | IOPS and registry battery readings, optional adapter metadata and bounded current-user task counters. Registry scales need hardware validation |
| Domain | [UsageReport](../Sources/BatteryCore/UsageReport.swift), [PerformanceReport](../Sources/BatteryCore/Performance.swift), [models](../Sources/BatteryCore/Models.swift) | Period aggregates, signed integration, charge/drain rates, runtime scenarios, session capacity experiments and CPU readings. See [metric contracts](metrics.md) |
| Durability | [SessionStore.swift](../Sources/BatteryCore/SessionStore.swift) via [CSQLite](../Sources/CSQLite/module.modulemap) | Additive sample-context tables, persisted sleep events, same-transaction observations, retention operations and existing v1 histories |
| Report reads | [ReportReader](../Sources/MacUnplugged/Insights.swift) | Actor-confined read-only SQLite handle. Report assembly occurs away from the UI; results return as Sendable value snapshots |
| Independent consumers | [Node server](../reporting/server.ts), [PySpark job](../analytics/interval_analytics.py) | Optional Node comparison and offline CSV analytics. Recording and local dashboard comparisons work without them |

## Ordering and failure modes

1. Launch opens the store. Live capture starts immediately and waits 30 seconds **after** each capture. Wake requests another capture. This is a target cadence, never a basis for energy arithmetic.
2. A utility task reads the internal battery and captures wall time and uptime. On battery, the main actor collects application names and a utility task samples current-user task counters. Optional foreground context samples only the frontmost app name. Check the generation after each await. A wake during an outstanding capture queues one fresh read.
3. SessionStore continues one known source for positive intervals up to 90 seconds. Missing battery, unknown source, invalid level or time, sleep, quit, clock discontinuity and lost writes break continuity at the last committed sample. Source switches start a fresh UUID. Charging flag and flow changes alone never split history.
4. An immediate transaction closes or opens sessions, writes the sample and stores process deltas only for continuing unplugged sessions. The active identity advances after commit. A failed transition or closure forces a break on the next successful observation. Direct callers may retry a rolled-back continuing discharge sample at its exact timestamp. Tracker treats failed writes as lost observations.
5. Tracker loads history even without a reading, keeps the selected UUID, refreshes active sessions through closure and reuses completed snapshots. A refresh error never replays a committed write. The detached daily health result checks the generation. The profiler still lacks a timeout.

The writer and session selection remain coordinated on the main actor. Period and 30-day report reads use a dedicated actor and read-only SQLite connection. Never share a raw SQLite handle across actors. The live recorder retains its 30-second after-capture cadence. The floating CPU panel polls at 30 seconds only while visible, with independent per-core and frontmost-task switches. It does not create a second battery sampling loop. Hardware CPU and screen-state accuracy and long-history responsiveness still need profiling.

## Storage contract

Resolve the first nonempty override in order, `MAC_UNPLUGGED_DB` then `BATTERY_SESSION_DB`. Otherwise use `~/Library/Application Support/mac-unplugged/history.sqlite`. Fall back to the sibling `Battery Session/history.sqlite` only if the new file is absent and the legacy file exists. Swift and Node must agree. Keep both paths intact. Never merge histories automatically or open either personal path in a test.

| Table | v1 invariant |
|---|---|
| `sessions` | Lowercase UUID for an unplugged session, Unix seconds for start and optional end. Only a live session should have an open end |
| `samples` | Integer ID, optional session FK, Unix seconds, charge, watts, external and charging flags, minutes, cycles, capacity and temperature. Legacy external rows retain NULL session IDs. New unplugged charging flags encode unknown as −1 in this nonnullable column |
| `connected_sessions` | Separate UUID, start and optional end. Last observation is the end or latest committed sample |
| `connected_samples` | New external observations only. Required session FK, level, Unix seconds, nullable watts, charging and optional telemetry. Indexed by session, time and ID |
| `process_deltas` | Unique sample ID and name, joules for the interval ending there. Names are sensitive. Ranking uses a contiguous ID range within a session, so sparse selections need a new query |
| `health` | One maximum-capacity percentage per local Gregorian day, replaced on conflict. No hardware identifier |
| `sample_context`, `connected_sample_context` | Nullable current mA, voltage V, design mAh, adapter rating, display state, optional foreground app and idle flag by sample ID. Cascading FK preserves older rows as unknown |
| `sleep_records` | Observed sleep start/end and optional fresh charge levels. Unpaired events and endpoint changes remain explicitly unknown |

The sessions view loads 100 sessions per source at a time and offers another page when available. Health queries can return 365 daily entries. These are read limits. Data is retained until user-requested deletion. The cutoff operation preserves active and boundary-spanning sessions and ungrouped legacy rows.

### M1 migration and recovery

Check user_version before selecting WAL. Reject unsupported versions. Create fresh v1 tables for version zero. Install the connected tables and indexes and close abandoned sessions of both kinds at their last sample or start in one immediate transaction. Keep foreign keys enabled. Failed DDL rolls back and can be retried on reopen. Never reconstruct old connections from unlinked samples. See [upgrade tests](../Tests/BatteryCoreTests/HistoryCompatibilityTests.swift).

Older binaries and Node continue reading discharge data. Older writers ignore the extension. Never launch a second writer or adjust user_version manually. Restore a consistent database backup only with writers stopped. Never copy a lone live WAL database.

## External interfaces and privacy

- The app issues a five-second comparison request to `127.0.0.1:8787/v1/compare` with distinct completed session UUIDs. The Node 24 service accepts GET, validates Host, rejects Origin and opens the database read-only. Loopback does not authenticate local processes. Service absence must leave recording usable. Do not share server error logs containing paths or IDs.
- Interval export contains `session_id,elapsed_seconds,start_watts,end_watts`. Empty watts stay empty. IDs can link records. Share synthetic fixtures only. The optional PySpark job validates column order and aggregates measured intervals. Keep its golden report aligned with Swift and test Node separately.
- Demo seeds an in-memory store, bypasses live sampling and hides the comparison UI. Use it for screenshots. The separate `--probe` command samples real hardware and process activity. Exclude it from CI and routine verification.

## M2 reminder delivery

After each committed reading, Tracker feeds [ChargeReminders](../Sources/MacUnplugged/ChargeReminders.swift) on the main actor. It saves preferences and one consumed flag atomically in `<database>.reminders.json` before dispatch. No SQLite migration, sample IDs, extra polling or network calls. Unreadable state pauses alerts until a preference edit. Sleep or a lost reading clears the baseline.

[ReminderSettings](../Sources/MacUnplugged/ReminderSettings.swift) handles opt-in. The [native notifier](../Sources/MacUnplugged/ReminderNotifier.swift) checks access before submitting an immediate local request. Demos use an in-memory preview. Recording continues independently.

## M3–M8 local insights

Each new reading and its optional telemetry/context are committed together, with additive `sample_context` tables. Historical rows with missing context remain unknown. `UsageReport` assigns bounded same-session intervals to a local day/week/month, keeps level, power and current coverage separate, and exports aggregate buckets without sample IDs, app names or process names. Foreground collection is opt-in. It samples the frontmost name when the display is on. Only matching endpoints count toward an app’s observed duration. It captures no window title, input content or event stream.

`PerformanceReport` uses a 10-minute, two-point live slope gate, a 30-minute cap and 90-second freshness. Historical mixed, screen, active and idle scenarios require at least three eligible independent sessions with rates within a 3× range. It reports held-out error separately. Capacity estimates require five sessions gaining at least 60 percentage points each, complete current and a matching explicit reference. They remain experimental. A design-reference mismatch greater than 5% makes the calculated ratio unavailable. Session detail also reports signed mAh and screen-state duration when known.

Sleep notifications record event boundaries independently of battery session IDs. Pre/post charge deltas require fresh observations near both boundaries and a continuous-clock check. They show charge change only. No energy is interpolated during sleep. The live floating panel reads CPU counters only while visible and resets comparisons across task switches, sleep and invalid counter sequences.

Settings provide appearance, opt-in collection, explicit history deletion and foreground-name clearing. Health owns the design reference. Usage and Sessions offer CSV exports. Local app comparison is the default. The separate Node service is optional. No database or export is transmitted by the app.

## Validation by stage

| Stage | Remaining evidence |
|---|---|
| M3–M4 | Implemented optional telemetry, live estimates, historical matched scenarios and experimental capacity views. Hardware validation and estimate thresholds remain open |
| M5–M6 | Implemented sampled display/app/idle context, optional process and CPU panels and observed sleep endpoints. Physical display, activity and sleep behavior remains to verify |
| M7–M8 | Implemented period reports, pagination, comparison, exports, preferences and deletion. Release checks for accessibility, overhead, upgrades and distribution remain |

See the [roadmap](roadmap.md) and [test procedures](testing.md). The design deliberately avoids a resident privileged helper, cloud database or a dependency on an Android device.
