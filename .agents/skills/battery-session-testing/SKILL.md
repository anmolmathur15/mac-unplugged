---
name: battery-session-testing
description: Exercise mac-unplugged session lifecycle, database recovery, migrations and compatibility with synthetic histories.
---

# battery session testing

Use paths relative to the repository root.

1. Read docs/testing.md and the current schema. Draw events and expected session IDs before execution. Include external-but-draining, pause, sleep between samples, clock rollback and launch recovery.
2. Build each database from fixtures/history-v1.sql in a new temporary directory. Never point tests at the default store. Check both override names and current versus legacy path selection using temporary roots.
3. Run scripts/check-fast.sh. For schema or export work run scripts/check-full.sh too. Check logical rows before and after a second reopen, integrity, foreign keys, rollback and Node version behavior.
4. Report an event-to-row matrix, commands and uncovered transitions. On loss or mismatch, stop migration work, preserve a minimal synthetic reproducer and identify the first failing transaction.
