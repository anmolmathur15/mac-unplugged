# ADR 0004 · Local battery and activity insights

**14 December 2026** · M3–M8

Extend v1 additively. Match telemetry to the source table and sample ID inside the existing transaction. Leave legacy values absent. Keep display state, idle status, optional foreground name and power independent. Treat a mixed interval as unknown. Do not monitor input contents or window titles. Pair system sleep events explicitly and require fresh charge endpoints for change.

Attribute a valid pair to its end in a half-open local calendar period. Look back 90 seconds to include the first pair. Pool elapsed time and measured energy separately. Battery usage is net percentage-point loss on battery, independent of charging gains. Disclose time coverage, missing current and uncertain context. Calculate local estimates from the latest 30 days, separately from OS reports. Never convert process joules into a whole-system share.

Keep collection at the existing cadence. Optional CPU readings run only for a visible panel. Use a user-confirmed design reference, explicit deletion with confirmation, local CSV export and opt-in app activity. Preserve the local ad hoc release path. No account, external submission or live test data required.
