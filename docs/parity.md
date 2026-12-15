# AccuBattery parity and Mac opportunities

**Research snapshot · 11 December 2026.** **Mac implementation update · 15 December 2026.** M1–M7 now include connected history, reminders, live performance, health trends and experiments, display/app/idle summaries, observed sleep, day/week/month reports, local comparison, retention and a floating monitor. Synthetic fixtures support calculations and UI behavior. Real notification delivery, telemetry calibration, display/sleep behavior, sustained overhead and distribution remain unverified. The vendor research date is unchanged.

The [product site](https://accubatteryapp.com/), [Google Play listing](https://play.google.com/store/apps/details?id=com.digibites.accubattery) (updated 6 November 2025) and [help center](https://accubattery.zendesk.com/hc/en-us) describe the Android product. This audit used published material and the Mac repository. It did not exercise a paid Android installation, verify regional entitlements, or calibrate sensors on a Mac. Older articles, release notes and proposed Mac additions are identified below.

## How to read the comparison

Each status describes **mac-unplugged today**. V indicates narrow source or synthetic evidence, not hardware validation. M3–M8 milestone names describe implementation stages. The final column gives remaining checks or the verification criterion. See [metric definitions](metrics.md) for formulas and limits.

| Code | Classification | Evidence standard |
|---|---|---|
| V | Existing and verified | Passing synthetic test or direct, reproducible source inspection for the narrow claim stated |
| U | Existing but unverified | Code exists but the claimed result needs hardware, UI or integration verification |
| P | Partially implemented | Some of the user journey works or the underlying data exists |
| M | Missing | No corresponding implementation found |
| E | Requires a Mac-specific equivalent | Adapt an Android interaction or measurement to a distinct macOS concept |
| X | Technically unavailable | Cannot establish the requested fact with the stated inputs or supported interfaces. Revisit if evidence changes |

The table classifies implementation state and evidence by feature. A V entry may only verify source behavior or synthetic calculations. It does not imply field accuracy, complete parity or release readiness.

### Repository evidence

- **Sensor** — [BatteryMonitor](../Sources/BatteryCore/Telemetry.swift) combines IOPS and registry fields. [Tracker](../Sources/MacUnplugged/Tracker.swift) coordinates capture and daily health. [App](../Sources/MacUnplugged/MacUnpluggedApp.swift) owns lifecycle and menu. [Dashboard](../Sources/MacUnplugged/Dashboard.swift) presents both kinds of history.
- **Store** — [SessionStore](../Sources/BatteryCore/SessionStore.swift) groups both kinds separately, pages sessions in groups of 100 per source and exports intervals. The dashboard reads up to 365 health entries. These queries preserve older data.
- **Math** — [EnergySummary and ProcessDeltas](../Sources/BatteryCore/Models.swift), [C sampler](../Sources/CBatteryProcess/CBatteryProcess.c), [reporting](../reporting/server.ts) and [analytics](../analytics/interval_analytics.py). Five original [SessionTests](../Tests/BatteryCoreTests/SessionTests.swift) passed, including PID reuse, gap splitting, relaunch, path precedence and [interval fixtures](../fixtures/intervals.csv). Ten [compatibility tests](../Tests/BatteryCoreTests/HistoryCompatibilityTests.swift) also passed. These checks establish behavior on supplied inputs.

## Charging, discharge and temperature

AccuBattery's [charging](https://accubattery.zendesk.com/hc/en-us/articles/210226065-Tab-1-charging-screen) and [discharging](https://accubattery.zendesk.com/hc/en-us/articles/210226125-Tab-2-discharging-screen) screens combine live readings with the last completed session. Its [USB explanation](https://accubattery.zendesk.com/hc/en-us/articles/360013127954-Why-does-the-current-and-voltage-differ-from-the-USB-line-measurements) identifies the battery as the measurement point. Compare with [IOPS keys](https://developer.apple.com/documentation/iokit/iopskeys_h/defines) and [Apple’s charging guidance](https://support.apple.com/en-gb/guide/mac-help/mh20876/26/mac/26).

| User need | Status | Mac evidence and dependency | Acceptance check |
|---|---|---|---|
| See level and power source | U · M1 | Sensor computes a percentage. Synthetic missing flags preserve unknowns. Hardware remains unverified. | Compare with macOS on AC, battery and a Mac without an internal battery. |
| Distinguish charging, noncharging and signed flow | V · M1 | [Demo](milestones/M1/drain.png) distinguishes external drain from a zero-power pause. No cause inferred. | Replay plugged in at −3 W, zero flow, full and absent flags. |
| Revisit charging intervals | V · M1 | Connected UUIDs, optional flags and signed readings survive repeated synthetic reopen. | Plug, pause, disconnect briefly, reconnect and relaunch. Preserve v1 rows. |
| Resume a discharge investigation | V · M1 | Store tests verify split, closure and reopen of unplugged sessions. | Keep 90 s continuous and split at 91 s. Never bridge sleep. |
| Distinguish live and last completed views | V · M1 | Tracker tests preserve dated selection through closure and new observations. | Switch power sources while an older selection stays dated. |
| See battery-side power | U · M3 | Sensor multiplies registry current and voltage. Sign and units depend on hardware. | Validate both directions and unavailable voltage against independent readings. |
| Inspect signed mA and V separately | U · M3 | Performance view shows registry-derived values and unavailable fields with units. Hardware scale remains unverified. | Compare signed values with an independent reference on supported Mac models. |
| Check temperature during heavy use | U · M3 | App shows a registry-derived °C value. Scaling needs model validation. | Confirm scale against an independent reference or suppress unsupported values. |
| Review thermal context over time | V · M5/M7 | Usage report buckets observed registry temperature and displays the period maximum. Synthetic aggregation covers missing readings. | Verify sensor scale per model. The app has no danger threshold or thermal diagnosis. |
| Review measured discharge Wh and W | V · M1 | Math passes the shared fixture with clipped discharge endpoints. | Keep invalid-only mean unavailable and valid zero distinct. |
| Inspect charge Wh, mean W and coverage | V · M1 | [Acceptance tests](../Tests/BatteryCoreTests/ConnectedSessionTests.swift) cover both vectors and invalid endpoints. | +12 W over 30 min gives 6 Wh. Excluding a 120 s hole leaves 5.6 Wh over 28 measured minutes across the window. |
| Compare mAh gained/lost, mean mA and percentage points per hour | V · M3/M7 | Performance and usage reports derive throughput and mean current from signed current samples, with independent coverage. Synthetic vectors exercise conversion. | Hardware unit and sign calibration remains pending. |
| Compare charger and cable combinations | P · M3/M5 | The app compares positive battery power across exact matched charge bands and observed display/idle states. It has no persistent charger or cable labels. | Validate selected sessions on hardware. Battery power cannot compare wall input or cable loss. |
| Derive wall input or cable loss from battery watts | X · M3 | System load and conversion losses are unobserved. Neither app establishes this from battery telemetry. | A known adapter rating must never populate measured input power. |

## Alarms, setup and runtime

See [initial setup](https://accubattery.zendesk.com/hc/en-us/articles/210224685-Getting-started-guide), [tips and settings](https://accubattery.zendesk.com/hc/en-us/articles/209507329-AccuBattery-settings-menu), [alarm channels and quiet hours](https://accubattery.zendesk.com/hc/en-us/articles/360010924954-Notification-and-alarm-settings-priority-importance-sound-hiding-the-persistent-notification-or-status-icon), [runtime examples](https://accubattery.zendesk.com/hc/en-us/articles/211277789-About-time-remaining-estimates) and [Apple notification authorization](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications).

| User need | Status | Mac evidence and dependency | Acceptance check |
|---|---|---|---|
| Learn the app, repeat onboarding and restore tips | M · M7 | Add optional explanations of sources, limits and privacy. | Skip, reopen and reset tips without deleting sessions. |
| Get a configurable charge reminder | V · M2 | Synthetic crossings and persisted rearming pass. Device delivery pending. | At 80%, 78→79→81→80→82 emits once. Reconnect below target to rearm. |
| Control sound, quiet hours and status independently | V · M2 | Independent preferences and overnight suppression pass synthetic tests. | Cross midnight, deny permission, change target and restart. Keep history usable. |
| Understand OS charging limits | V · M2 | Version-gated guidance in the packaged UI. [Apple Charge Limit](https://support.apple.com/en-mo/102338) supports 80–100% on Apple silicon with Tahoe 26.4+. Occasional full charges can occur. | Offer version-gated Settings guidance. Alerts must never claim hardware control. |
| See macOS time to full or empty | U · M3 | Sensor uses IOPS ETA only with matching source and charging flags. It is labelled as the macOS estimate. | Compare with Battery settings across charge and load states. |
| Estimate time to a chosen target | V · M3 | Uses a fresh measured slope with ≥10 min, ≥2 pp and matching state. A target projection is shown separately from OS ETA. Synthetic rate and target examples exist. | Taper and load changes remain model limits. Hardware backtesting pending. |
| Predict mixed use and full-battery runtime | V · M3/M5 | Historical mixed-use scenario requires three stable eligible completed sessions. Shows remaining and from-full projections, eligibility and held-out error when available. | Synthetic example and held-out tests do not promise future battery life. Test against held-out device sessions. |
| Compare screen-on and screen-off scenarios | V · M5 | Historical runtime scenarios use stable sampled display states. Mixed/unknown intervals are not assigned to either scenario. | Confirm display sleep on built-in/external displays and clamshell Macs. |

## Battery health, degradation and uncertainty

The [health guide](https://accubattery.zendesk.com/hc/en-us/articles/209507189-Tab-3-battery-health-screen) describes version 2 using the last five qualifying charges. Its older FAQ mentions 20 points. The [missing-data guide](https://accubattery.zendesk.com/hc/en-us/articles/211199265-Why-are-some-data-values-missing) gives roughly 5 points for a preview and at least 60 for long-term results. Wording differs at exactly 60. These are vendor heuristics to test, not Mac validation thresholds. See also [manual benchmarking](https://accubattery.zendesk.com/hc/en-us/articles/213575425-How-to-manually-benchmark-your-battery-health), [wear methodology](https://accubattery.zendesk.com/hc/en-us/articles/210224725-Charging-research-and-methodology), [Apple cycle counts](https://support.apple.com/en-us/102888) and [battery health management](https://support.apple.com/en-mide/102589).

| User need | Status | Mac evidence and dependency | Acceptance check |
|---|---|---|---|
| Track macOS maximum capacity over time | U · M4 | Daily system_profiler reads are stored and drawn as a dated capacity trend. | Compare parser values and recalibration changes with System Information on supported models. |
| Read full charge capacity in mAh | U · M4 | Sensor assumes AppleRawMaxCapacity has compatible units. | Gate on validated hardware and reject absent or implausible units. |
| See hardware cycle count | U · M4 | Sensor reads CycleCount. This is a Mac-specific baseline. | Compare with System Information across partial charges. |
| Confirm or correct design capacity | V · M4 | Settings on Health accepts an explicit mAh reference. A registry reference mismatch suppresses the ratio. | Validate reported design capacity units and reference per pack model. |
| Estimate capacity per session | V · M4 | Experimental estimates use qualified full charge sessions and show a five-session median, range and exclusions. Synthetic math tests pass. | Verify against independent pack-capacity measurements before treating as health data. |
| See estimated health, trend, sample count and total charge | V · M4 | UI separates daily macOS health, capacity estimates, user reference and discharge equivalents. | Synthetic data validates presentation. Long-term comparison against independent capacity data is pending. |
| Inspect accepted and rejected estimates | V · M4 | Health view plots the five latest accepted estimates and displays rejection reasons. | Validate gauge stalls, replacement changes and extreme values on hardware. Do not equate estimates with wear. |
| Check a reading against a benchmark | E · M4 | Offer a guided comparison to OS data during ordinary use. | Report unexplained divergence without recommending a forced deep discharge. |
| Preview wear at target, track session and daily wear, compare charge gained per wear cycle | E · M4 | The vendor uses a phone voltage model. Prefer labeled charge throughput and observed health changes. | Keep equivalent usage separate from hardware cycles. Withhold numerical wear and efficiency scores pending independent validation. |
| Recover actual chemical damage from a session | X · M4 | Pack readings cannot uniquely identify irreversible loss or a cell-level wear curve. | Never translate pack voltage or a percentage change into a precise damage claim. |

## App activity, display and sleep

The [Android discharge guide](https://accubattery.zendesk.com/hc/en-us/articles/210226125-Tab-2-discharging-screen) associates device drain with the foreground app, including unrelated background work. The [glossary](https://accubattery.zendesk.com/hc/en-us/articles/209511389-Glossary) distinguishes deep sleep from standby. On Mac, use separate [workspace events](https://developer.apple.com/documentation/appkit/nsworkspace) for system sleep, [display sleep](https://developer.apple.com/documentation/appkit/nsworkspace/screensdidsleepnotification) and app activation. [Activity Monitor Energy Impact](https://support.apple.com/en-mt/guide/activity-monitor/actmntr43697/mac) is a relative indicator.

| User need | Status | Mac evidence and dependency | Acceptance check |
|---|---|---|---|
| Trust per-process counter differences | V · M5 | Math tests PID and start identity, reset and nJ conversion. | Reused PID and falling counter must contribute no spurious joules. |
| Investigate the biggest consumers | P · M5 | Same-user task energy deltas and names appear for unplugged sessions. Name grouping and task access are incomplete. | Verify OS coverage. These estimates do not account for total system draw. |
| Inspect per-app time and associated drain rate | V · M5 | Optional foreground names and stable screen-on interval time are locally aggregated. UI labels this as associated activity, not causal app energy. | Check app switching and identity on device. Never assign all battery use to the focused app. |
| Recover exact whole-system energy by app | X · M5 | Incomplete counters cannot partition shared display, GPU and system costs. | Leave unattributed consumption unexplained. Never force shares to total 100%. |
| Compare display-on/off charge, drain and time | V · M5 | Period reports separate known screen-on, screen-off and unknown intervals. Screen-off counts awake intervals only. Synthetic accounting tests cover state separation. | Verify display events on external displays and clamshell hardware. |
| See active versus idle runtime | V · M5 | Uses five minutes without input for idle status. Historical forecasts require three qualifying sessions in each state. Input silence cannot establish human attention. | Validate system API and supported states. Treat idle as an estimate. |
| Review overnight change and wake frequency | V · M6 | Sleep records store observed OS sleep/wake boundaries and charge changes only with fresh endpoints. Timeline distinguishes unknown readings. | Missed events, app-closed intervals and intervening charging remain unknown. Hardware verification pending. |
| Reproduce Android deep-sleep fraction exactly | X · M6 | Workspace events do not expose Android residency semantics. | Never infer sleep percentage from gaps or screen-off duration. |

## History, premium functions and Mac extensions

The [Play Pro list](https://play.google.com/store/apps/details?id=com.digibites.accubattery) confirms themes, extended history, notification detail and ad removal. The [2019 premium article](https://accubattery.zendesk.com/hc/en-us/articles/209507129-What-do-I-get-with-AccuBattery-premium) adds overlays and flags Android 7 process restrictions. A [2025 guide](https://accubattery.zendesk.com/hc/en-us/articles/213575425-How-to-manually-benchmark-your-battery-health) still references overlays. The [history article](https://accubattery.zendesk.com/hc/en-us/articles/210226445-Tab-4-charge-history-screen) describes a 150-card window. Today's exact cap, overlay compatibility, prices and paid field list remain unverified. Functional parity does not require adding purchases.

| User need | Status | Mac evidence and dependency | Acceptance check |
|---|---|---|---|
| Open historical charge and discharge details | V · M1/M7 | Both kinds show endpoints, duration and coverage. Connected detail also shows positive, negative and net Wh. | Check dates, duration, level endpoints and signed change after restart. |
| Pro · Open sessions older than 24 hours | V · M7 | Sessions are searchable within loaded history and older pages load incrementally by type. | Synthetic paging test covers >100 entries; on-device long-history interaction remains to check. |
| Inspect day, week and month graphs | V · M7 | Local summaries provide hour/day buckets and calendar period navigation. Tests cover period boundaries and daylight-saving days. | Hardware results depend on observation coverage and local calendar. |
| Pro · Detailed ongoing statistics | V · M7 | Settings independently control menu-bar percentage, watts and reminder state; the floating panel provides opt-in values. | Keyboard navigation and menu-bar overflow remain to verify. |
| Pro · Dark appearance | V · M7 | System, Light, Dark and Black appearance choices are implemented. | Check contrast and appearance persistence with real OS settings. |
| Pro · True-black theme | V · M7 | Black appearance is implemented. | Confirm chart selection, contrast and focus visibility. |
| Pro · Floating battery current | V · M7 | Floating panel shows available signed current, voltage and watts. | Fields and freshness depend on hardware telemetry. |
| Pro · Per-core CPU overlay | V · M7 | Visible-only monitor reads Mach per-core ticks at 30-second intervals. | Confirm supported processor behavior and collector overhead on device. |
| Pro · Foreground-process CPU overlay | V · M7 | Optional frontmost-task CPU estimate uses task CPU deltas and counts one core as 100%. | Validate switching and access behavior on hardware. |
| Pro · Ad-free use without upsells | V · M8 | Direct inspection of App and [package](../Package.swift) finds no ad or upgrade flow. | Recheck packaged screens and dependencies before distribution. |
| Compare completed sessions locally | V · M7 | App computes comparisons from local stored sessions. The optional Node service remains a separate read-only comparison path. | Automated comparison and packaging checks are recorded in the active milestone. |
| Export intervals and reproduce calculations | V · M7 | Existing session export and new aggregate period CSV are explicit user actions. Period totals omit IDs and app names. | Review chosen export fields before sharing. Treat interval session IDs as linkable. |
| Explore without personal history | V · M8 | Demo uses in-memory SQLite and synthetic readings. Gallery screenshots carry a demo label. | Packaged demo launch is reproducible. It does not validate live collection. |
| Stay useful with denied permissions or no battery | P · M8 | App has an unavailable state. Additional collectors must degrade independently. | Test a desktop Mac, denied notifications and unreadable process counters. Preserve past sessions. |

For a future audit, record the Android version, device, entitlement and observed screen for each disputed behavior. Recheck hardware assumptions per Mac family and OS build. Keep estimates, independent tests and native OS reports distinguishable in every comparison.
