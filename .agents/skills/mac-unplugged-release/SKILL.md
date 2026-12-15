---
name: mac-unplugged-release
description: Check mac-unplugged local release readiness, bundle metadata, distribution blockers and upgrade evidence.
---

# mac unplugged release

Use paths relative to the repository root.

1. Read docs/release.md. Identify the target channel, previous database version and hardware matrix. Use the installed signing-entitlements and packaging-notarization skills for platform detail.
2. Run scripts/check-full.sh. Compare scripts/Info.plist and staged bundle identifiers, versions and minimum OS. Inspect signature, entitlements, architecture and synthetic upgrade evidence. Launch only the bundled demo.
3. Report pass, fail or untested per gate with exact commands and distribution blockers. Stop at local checks unless separately authorized. Never export signing material, submit to a notary or publish as a side effect of verification.
