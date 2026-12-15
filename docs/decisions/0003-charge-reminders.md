# ADR 0003 · One local reminder per observed connection

**Accepted for M2 · 2026-12-12** · [R2](../PRD.md) and [crossing rule](../metrics.md)

A history UUID can change without unplugging. Persist a consumed flag independently of history segments. A trustworthy battery-source observation clears it, including while alerts are disabled. The first valid external observation below target establishes a baseline. An initial level at or above target consumes the opportunity silently. An upward crossing uses the unrounded charge percentage, independent of charging flag and watts. Reconnect below target to rearm.

Discard the baseline on sleep, unknown source, invalid spacing, failed recording, launch, target edit or enable change. Keep the consumed flag. Quiet time, denied permission and failed delivery consume a crossing without retry. Overnight quiet hours use local time including the start and excluding the end. Matching times silence the whole day. No catch-up notifications.

Persist settings and the flag together by atomic replacement beside the selected history database. No schema edit or new telemetry. Write before notification dispatch. If state cannot be saved, suppress delivery and surface an error. Use memory and a fake notifier for demos and tests. The main actor owns state. Recheck authorization before sending and invalidate stale asynchronous work on interruptions or edits. Recording never waits for delivery.

Reminders default off at 80%. Ask permission on explicit opt-in only. Menu percentage remains an independent choice. A reminder cannot stop charging. Give guidance for Notifications and Battery settings.

Acceptance includes the 78→79→81→80→82 vector, denial, sound, overnight suppression, target edits, sleep, launch, rearming, persistence failure, historical regressions and packaged demo screenshots. The visual redesign keeps control labels, native selection and measured units.
