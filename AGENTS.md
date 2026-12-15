# Repository Guidelines

## Project Structure & Module Organization

- `Sources/MacUnplugged/` contains the SwiftUI menu bar app, history window, and `Tracker`. Keep telemetry, energy calculations, and SQLite storage in `Sources/BatteryCore/` so they can be tested independently.
- `Sources/CBatteryProcess/` samples process energy on Apple silicon. `Sources/CSQLite/` exposes SQLite to Swift.
- `reporting/` provides the optional read-only comparison API. `analytics/` processes exported intervals with PySpark.
- `scripts/` contains the app packaging script and `Info.plist`. The README screenshot lives in `docs/demo.png`.

## Build, Test, and Development Commands

Use macOS 15+ and Xcode 16+. Run commands from the repository root.

- `./scripts/build-app.sh` builds the release executable, bundles it in `dist/`, and verifies its ad hoc signature.
- `open dist/mac-unplugged.app` starts live recording.
- `open -n dist/mac-unplugged.app --args --demo` launches a separate instance with synthetic, in-memory history. Use it for UI checks and screenshots.
- `node reporting/server.ts` starts the comparison API on `127.0.0.1:8787` with Node.js 24.

## Coding Style & Naming Conventions

Indent Swift, C, and Python with four spaces and TypeScript and JavaScript with two. Use `UpperCamelCase` for Swift types, `lowerCamelCase` for Swift methods and properties, and `snake_case` for Python functions. Follow nearby code for formatting. The repository has no configured formatter or linter.

## Testing Guidelines

- Run `swift test` for XCTest cases in `Tests/BatteryCoreTests/`. Name methods after the behavior, such as `testPowerConnectionAndSamplingGapsSplitSessions`.
- Run `node --test reporting/test.mjs` for API fixtures. Prefix it with `BATTERY_HTTP_TEST=1` to exercise HTTP on loopback.
- With PySpark installed, run `python3 -m unittest discover -s analytics -p 'test_*.py'` for analytics.

When changing energy calculations, run both Swift and Python suites. Both compare `fixtures/intervals.csv` against `fixtures/session-report.json`. Cover missing readings and gaps over 90 seconds. No coverage percentage is specified.

## Commit & Pull Request Guidelines

The two existing commits use short, capitalized imperative subjects without prefixes or trailing periods, such as `Rename project to mac-unplugged`.

In pull requests, describe the behavior change, link related issues, and list checks run. Include demo screenshots for UI changes. Keep personal SQLite databases and interval exports out of commits.

## Project workflow

Read [current evidence](docs/milestones/M0.md), [roadmap](docs/roadmap.md) and the latest milestone before implementation. Consult [requirements](docs/PRD.md), [architecture](docs/architecture.md), [decisions](docs/decisions/0001-foundation.md), [metrics](docs/metrics.md) and [parity](docs/parity.md). Follow the [milestone workflow](docs/development-workflow.md).

1. Inspect implementation and dependencies. Plan one bounded outcome and acceptance examples.
2. Select [specialists](docs/agent-orchestration.md) only as needed. Agree interfaces and exclusive paths before parallel work. Respect runtime limits, at most three children, and avoid recursive delegation. Require reproducible evidence from each specialist.
3. The Astra lead integrates, verifies, launches the synthetic demo and inspects affected behavior. Request fresh independent review after implementation. Fix findings, repeat checks, update decisions and progress, and report gaps.

Use `./scripts/setup-dev.sh` for local dependencies, `./scripts/check-fast.sh` for native checks and `./scripts/check-full.sh` before implementation handoff. Use `./scripts/run-demo.sh` for UI review. Distinguish synthetic, device, CI and release evidence. See [testing](docs/testing.md).

## Data and measurement boundaries

Never open personal history from a test or launch another live writer. Preserve both database paths and override names. Test migrations on synthetic copies. Protect exports, process names, session IDs and logs. Separate power source, charging, signed flow, display and sleep. Exclude invalid endpoints, nonpositive durations, gaps over 90 seconds and interrupted segments. Show estimates and coverage. Process estimates cannot account for total system draw.

## Git delegation

Delegate user-requested routine Git work including fetch, pull, push, status, commit and branch operations to the existing global `git` agent using `gpt-6.1-terra` at high effort. Reuse it when available. It reports conflicts to the lead, who edits conflicted files and completes the interrupted operation. Preserve unrelated work. Do not commit, push or publish without authorization.
