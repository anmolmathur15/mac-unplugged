# Native interaction and accessibility

## Surfaces

Use the menu extra for the current snapshot and reminders. The history window provides Today, Usage, Performance, Health, Sleep, Sessions and Settings. A separate floating panel provides opt-in CPU and battery details. Keep standard macOS controls, SF Symbols, system spacing, sidebar selection, localized dates and native keyboard shortcuts. The history window uses a 720 × 540 pt minimum and scrolls detail. Check compact and expanded sizes and enlarged text.

| Surface | Reading order and action |
|---|---|
| Menu | Level or optional signed battery W, source and charging state, plus Today, history, floating monitor, reminders, Settings and Quit. Keep history reachable without a reading |
| Today and Usage | Live instrument, screen time, battery level chart, battery use, projected runtime, period picker and local period aggregates. Distinguish unknown display intervals from measured screen-off time |
| Performance and Health | Show units, observation time, OS estimates and historical scenarios separately. Label model-based runtime, charging comparisons and capacity estimates with their eligibility and limits |
| Sleep and Sessions | Show only observed sleep spans and observed wake counts. Keep disconnected sessions selectable and export explicit |
| Settings and floating monitor | Provide user controls for app-name collection, CPU panels, display, history retention and reminders. Explain deletion and request confirmation for destructive local changes |
| Charts | Label axes, signs, units and time zone. Break lines at missing observations. Include accessible labels and selected values without requiring hover |

## Visual and semantic rules

Use the [adaptive palette](../Sources/MacUnplugged/DashboardStyle.swift) with an ink battery instrument, ivory segments, slate level and coral power. Stack the gauge on narrow screens. Offer System, Light, Dark and Black appearance. Use semantic SwiftUI type styles, monospaced digits for changing numbers and clear selection. Reinforce power direction with a sign, text and symbol. Use zero as a visible power reference. Display percent for level and percentage points for change. Present Wh separately from W and task J. Distinguish OS reports, measured aggregates and projections in labels or nearby help.

Use “External power · Not charging” when only flags are known. Reserve “Calculating” for a pending estimate. Show “Unavailable” for unsupported fields and the observation time for stale data. Keep unknown controls non-destructive. Preserve focus during refresh. Avoid motion on each sample. Respect Increase Contrast, Reduce Motion and system appearance. Test explicit dark and true-black modes in M7.

## Review

Use synthetic data. Switch sessions, find a dip and compare the interval before it. Reopen each surface using the menu. Navigate controls by keyboard and VoiceOver, including units, period navigation, selection, chart summaries, privacy settings and failure messages. Verify focus, long localized labels, empty history, no internal battery, denied access, stale data and menu overflow. Keyboard and VoiceOver checks are still required. One screenshot cannot prove accessibility.
