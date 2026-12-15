# Roadmap and exit criteria

[Foundation](milestones/M0.md) · [Current evidence](milestones/M3-M8.md) · [Scope](PRD.md) · [Detailed parity](parity.md)

M3 through M7 are implemented locally. M8 has a tested local candidate. External distribution remains pending. Each stage requires a passing [workflow](development-workflow.md), updated evidence, independent review and explicit disclosure of remaining device tests. An experiment can conclude “unsupported.”

| Stage | Dependency and delivery | Exit evidence |
|---|---|---|
| M0 · Foundation | Existing package. Configure roles, skills, hooks, tests, research and local CI definition | See M0 for observed results and activation gaps |
| M1 · Connected history | Implemented locally with [additive v1 storage](decisions/0002-connected-history.md), independent source and charging flags, measured time, directional energy, coverage, detail and demo | Synthetic charge, mixed flow, split, sleep, recovery and legacy database tests. Unplugged CSV and Node remain compatible. Packaged selection tour inspected. Hardware checks pending |
| M2 · Target reminders | Implemented opt-in target, independent connection state, quiet hours, sound, menu percentage, Settings guidance and dashboard refresh | Fake notifier and clock. One request for 78/79/81/80/82 at 80%. Reconnect below to rearm. No retroactive startup or target-edit request. Synthetic denial, sleep and relaunch passed. Real delivery pending |
| M3 · Live performance | Implemented signed mA, V, W, thermal and adapter information when available, measured throughput, scenarios, matched charging and forecast checks | Synthetic rates, missing values and held-out examples pass. Validate hardware units and actual forecast error |
| M4 · Health | Implemented dated OS health, reference and raw capacity, cycle count, observed equivalents and experimental session estimates | Synthetic exclusions and pack changes tested. Independent capacity calibration remains open |
| M5 · Usage | Implemented screen-on/off, active and idle summaries, optional frontmost names, battery loss and run times, task counters and conservative helper grouping | Test coverage includes missing states, timing and privacy. Physical displays, task availability and live collector cost remain open |
| M6 · Sleep | Implemented persisted sleep and wake events, period totals and observed endpoint changes | Synthetic overlap and wake boundaries tested. Overnight device changes remain open |
| M7 · History and Pro | Implemented calendar summaries, thermal peaks, comparisons, CSV, searchable paged sessions, tips, themes, menu controls and floating monitor | Synthetic tests and packaged screenshots. Pending physical interaction, keyboard and VoiceOver coverage |
| M8 · Local candidate | Additive v1 storage, user-confirmed retention actions, local ad hoc bundle, app icon and synthetic profiling | [Release checklist](release.md). External signing, notarization, fresh installations, other OS versions and device validation remain open |

The next step is a device validation pass using the [hardware protocol](testing.md). Preserve the distinction between estimated battery life, OS reports and measured intervals. No publication or paid entitlement is part of this build.
