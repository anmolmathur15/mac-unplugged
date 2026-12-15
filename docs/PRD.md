# Product requirements · mac-unplugged

**Status** · M1–M7 product journeys are implemented locally, with synthetic and source-level evidence recorded by milestone. M8 distribution work is in progress. Hardware calibration, sustained-use profiling, accessibility, upgrade and release checks remain open. Code presence and synthetic results do not establish device accuracy or release readiness. See [parity](parity.md), [roadmap](roadmap.md) and [metric contracts](metrics.md).

## Purpose and audience

Help Mac laptop owners answer three questions from local evidence. How much time do I have before I need power? What changed during a drain spike? How does my battery behave over weeks of charging? An unplugged student needs a quick menu answer. A developer tracing a long build needs interval detail. An owner comparing batteries needs dated health observations with their limitations.

Build a native, offline-first macOS 15+ menu bar app. Recording, investigation and basic history must work without an account, browser, server, privileged daemon or additional software. Preserve access to history when no battery or optional sensor is available. Additional reporting tools remain optional.

## Requirements and proof

| ID | Outcome | Release condition |
|---|---|---|
| R1 · M1 | Inspect external power and unplugged sessions after restart | Show distinct source, charging flag and signed flow, dates, duration, level change, energy and measured time. Preserve unknowns. Pass the [M1 vectors](milestones/M1.md) and old-store tests |
| R2 · M2 | Receive one optional target reminder per eligible connection | No surprise alerts on startup, denial, edits or repeated crossings. Explain system controls. Core recording works without permission |
| R3 · M3 | Compare charging speeds and plan runtime | Implemented live macOS estimates and gated linear rates, target projections, historical mixed, screen-on, screen-off, active and idle scenarios, matched charge-band comparison and held-out checks. Estimates show eligibility and error. Requires model-specific hardware validation before relying on them |
| R4 · M4 | Interpret health changes | Implemented dated OS capacity, cycle count, reported capacity, editable design reference, full/reference ratio and experimental session estimates with exclusions. These remain separate from OS health and need independent pack validation |
| R5 · M5 | Investigate drain while working | Implemented local process deltas, optional foreground names, observed display and idle buckets, per-process CPU monitor and aggregate drain. Attribution remains incomplete and cannot apportion total system energy |
| R6 · M6 | Understand overnight change | Implemented persisted observed sleep/wake intervals and fresh boundary readings. Missed events, stale endpoints and intervening power changes remain unknown |
| R7 · M7 | Find and compare older sessions and customize presentation | Implemented local day/week/month summaries, loaded-history filtering and pagination, session and period exports, local comparison with optional Node, appearance, preferences and floating monitor. Keyboard, VoiceOver and long-history usability need review |
| R8 · M8 | Upgrade safely and trust the collector | Local release and retention controls are implemented. Distribution signing, real-machine upgrade, compatibility, collector overhead and channel checks remain before release |

## Quality and exclusions

- Never overwrite personal history to repair an incompatible store. Include migration and read-only consumer compatibility in the same change.
- Show a dated unavailable state instead of manufacturing readings. Keep optional capabilities independent. Use supported APIs and disclose hardware assumptions.
- No advertising, personal analytics uploads, charge control, forced calibration, unsupported cell degradation score or reconstruction of time while closed. No promise of equivalent Android algorithms.
- Keep process data local. Require explicit export, preview its fields and explain session linkability. Design retention and deletion controls before broader distribution.
- Test the two peer tasks in [README](../README.md) with consent, plus “find the last charge and explain its coverage.” Record completion unaided, first misunderstanding and a reproducible synthetic case. No publishing or issue creation without authorization.

## Open decisions

Preserve the [M1 storage contract](decisions/0002-connected-history.md). Establish hardware support and measured collector budgets before enabling additional polling. Choose distribution channel, retention defaults and policy for experimental estimates before release. Track decisions in [ADRs](decisions/0001-foundation.md).
