# Verification handbook

## Reproducible gates

Use a trusted checkout on macOS 15+ with full Xcode 16+. The scripts default to /Applications/Xcode.app for Swift. Set `DEVELOPER_DIR` for another full installation. Install Python 3.12 and JDK 21 for the full suite. [setup-dev.sh](../scripts/setup-dev.sh) provisions a local Python environment and, on Apple silicon when needed, a checksum-pinned Node 24 binary. Use `NODE24_BIN` or `PYTHON_BIN` to select other executables. Use absolute paths.

| Command from root | Scope |
|---|---|
| `./scripts/setup-dev.sh` | Install pinned development packages. Requires network for missing dependencies. No global selection change |
| `./scripts/check-fast.sh` | One SwiftPM invocation builds the executable, C, SQLite bindings and tests. Pass a test filter for focused work, e.g. `./scripts/check-fast.sh UsageReportTests` |
| `./scripts/check-full.sh` | Validate required tools, hook behavior, project definitions, private filenames, local links, fast suite, Node fixtures including loopback, Spark, plist, release bundle and ad hoc signature. Fails on missing tools or changed inputs |
| `./scripts/run-demo.sh` | Build and open a separate in-memory demo. Does not stop existing recorders |
| `swift test --filter HistoryCompatibilityTests` | Focus recovery tests after selecting full Xcode for the shell |
| `python3 -B scripts/test_hooks.py` | Simulate hook events with disposable state, without requiring trust |

Do not disable SwiftPM sandboxing to fix a nested sandbox error. Use the approved Xcode execution context. For a failed preflight run fast separately. Use a free 127.0.0.1:8787 and allow Spark local sockets. Never terminate an unknown listener. Check Java selection, both Python paths and `node -v` if setup fails. Java 22 also passed locally. A warning about a Spark socket is recorded separately from unittest status.

## Synthetic UI smoke

After packaging, run from a logged-in Mac desktop. Confirm “Demo data,” the daily summary, connected and unplugged sessions, power dip, health chart and process ranking. Each capture command opens a separate in-memory instance and exits. Choose a fresh directory for each tour.

```bash
shot=$(mktemp -d "$PWD/.build/demo.XXXXXXXX")
open -W -n dist/mac-unplugged.app --args --demo-screenshot "$shot/history.png"
sips -g pixelWidth -g pixelHeight "$shot/history.png"
open -W -n dist/mac-unplugged.app --args --demo-tour "$shot/tour"
open -W -n dist/mac-unplugged.app --args --demo-gallery "$shot/pages" --demo-light
open -W -n dist/mac-unplugged.app --args --demo-screenshot "$shot/monitor.png" --demo-monitor
open -W -n dist/mac-unplugged.app --args --demo-screenshot "$shot/empty.png" --demo-empty
```

The tour changes the same observable selection IDs as the session and interval pickers. Compare the [expected states](milestones/M1.md) with the nine PNGs. For pointer checks run `./scripts/run-demo.sh`, choose Sessions, select the 30-minute connected session and inspect minutes 9, 12, 16 and 19. Select the single observation, then the in-progress unplugged session. Select intervals 5 and 26 and check the ranking reverses. Use `open -n dist/mac-unplugged.app --args --demo-empty` for no history.

Record menu behavior, physical input, resizing and accessibility separately following [design system](design-system.md). Demo mode skips the live collector. A live probe and normal app launch involve personal device data. Exclude both from routine CI.

## Data and migration tests

1. Use only in-memory or fresh temporary databases. Both scripts override both database variables for test processes. Swift tests also choose their own temporary roots. Node fixtures set the database for spawned servers. Do not copy a user's store.
2. Keep [v1 SQL](../fixtures/history-v1.sql) frozen. Test empty creation, v1 with completed and interrupted sessions, NULL external links, nullable watts, a process delta and daily health. Verify current and legacy paths and both override priorities.
3. Reopen twice. Compare dates, IDs, aggregates, export blanks and absence of process names. Expect integrity_check = ok and empty foreign_key_check. Inject failing DDL to check rollback. Reject a newer schema before closing its open sessions. A newer schema must retain its prior journal mode.
4. For a new migration add failing steps mid-upgrade, concurrency and disk failure simulations, read-only consumer compatibility, old binary behavior and a tested restoration plan on synthetic copies. Bind schema version changes to the transaction. Tests cover schema creation, a collision during extension, process key failure, rejected insert, failed disconnect and rejected closure. Synthetic triggers simulate errors without exhausting real storage.
5. For arithmetic changes derive expected values by hand, update the shared CSV and JSON together and run both languages. Node comparison uses separate fixtures. Add a matched regression there when it consumes the metric. Cover 0, negative, 90, 91 seconds, nonfinite, zero and mixed signs, duplicate dates and missing endpoints.

### M1 focused suites

After selecting full Xcode, use `swift test --filter ConnectedSessionTests` for directional integration, gaps, noncharging, mixed signs and relaunch. Use `swift test --filter TrackerTests` for stale reads, wake, cached selection, no battery and demo isolation. The test target injects a temporary store, process and battery readers, clock and app-name provider. TelemetryTests supplies synthetic IOPS dictionaries. Node HTTP tests include an unrelated connected UUID and expect a 404 for attempts to compare it.

## Performance and hardware protocol

Compare release builds on the same hardware family, OS, power state, brightness, charge band and workload. Use a clean synthetic dataset and identical 100 and 1,000-session stores with a long selected session. Start with a two-minute warmup then three ten-minute windows per case. Document changes in conditions.

- Measure dashboard open, hidden and repeated selection using synthetic inputs. For authorized live sampling use a dedicated test environment with both database paths overridden and no second writer. Confirm the override in the launched process. Compare on-battery process sampling, external power and daily health refresh separately.
- Use Instruments Time Profiler and Allocations, Activity Monitor and SQLite query plans. Record CPU seconds per elapsed second, wakeups/s, resident MiB, median and worst capture and interaction latency, and growth of database plus WAL in bytes/hour. Keep traces and process identifiers private. Note missing counters.
- Report median, spread and absolute delta against baseline. Repeat noisy runs. Investigate sustained increases beyond run-to-run variation or missed cadence before accepting. Establish numeric budgets from measurements. Energy Impact is relative. Demo cannot establish collector cost.
- On actual test machines verify charging, hold, unplug, full, missing sensors, no battery, sleep, wake and relaunch. Compare time-aligned OS properties, explicitly test Apple silicon and document unavailable Intel behavior. Never infer hardware accuracy from a fixture.

Record OS, tool versions, command, status, scope and outstanding cases in the active milestone. CI runs the same full command without GUI or live hardware.

## M2 reminder checks

Run `swift test --filter Reminder` with full Xcode. After packaging, use `open -n dist/mac-unplugged.app --args --demo-preview` to see an in-memory crossing. Change the target and press **Preview target crossing**. Substitute `--demo-reminders` for quiet hours, `--demo-denied` for simulated denial or `--demo-compact` for narrow history. Add `--demo-light` for light appearance. No demo asks for notification access.

For a separate manual device check, quit any previous writer and use an isolated test account. Open the packaged app, opt in below the target and confirm one request across repeated crossings. Check foreground and background delivery, denial, sound, quiet hours and relaunch. Wait for a recorded unplug before reconnecting below target. Record Focus and notification settings alongside the result. Never use personal history for automated checks.

## M3–M8 focused checks

Use `./scripts/check-fast.sh ReportIntegrationTests` for the combined demo, local comparisons, clock rollback and clearing app data during capture. Target `PerformanceTests` for projection gates and `InsightsStoreTests` for additive upgrades and cleanup. The full script already runs the native tests. Skip a separate fast run immediately before it.

The gallery exercises all sidebar pages and switches Usage to week and month. Compare Today’s recorded screen time with Usage. The synthetic current discharge ends at 73% at −15 pp/h, giving 4 h 52 min locally. The fixture supplies a separate macOS estimate. Compare the first sleep with the next day's wake. Check Settings at minimum width with `--demo-compact` and `--demo-black`. Add `--demo-intro` to show onboarding. All demo options keep preferences in memory.
