# Release readiness

The current packaging target is an ad hoc local app. The local candidate is version 0.2.0, build 2. External distribution remains undecided. The bundle is a menu extra (`LSUIElement`), with local networking enabled for optional reports. No product entitlement changes were made.

## Local candidate

Run [full checks](testing.md). Inspect the exact staged app using these read-only commands.

```bash
app=dist/mac-unplugged.app
plutil -p "$app/Contents/Info.plist"
file "$app/Contents/MacOS/mac-unplugged"
codesign --verify --strict --verbose=2 "$app"
codesign -d --entitlements - "$app"
```

Check the bundled Resources/AppIcon.icns against scripts/AppIcon.icns. Regenerate only for design changes with `./scripts/make-icon.swift`. Check bundle identifier against scripts/Info.plist, marketing and build versions, 15.0 deployment floor, architecture and explicit entitlements. Test the packaged demo. Validate a fresh install and upgrade on isolated test accounts, both history paths, unsupported schema, missing battery, offline startup, reporting service absent, accessibility, retention controls and [collector cost](testing.md). Document only aggregate results. Never include a DB, personal export, trace, account secret or signing key in a bundle or support report.

## Distribution decision

For direct distribution, assess every API and entitlement, hardened runtime, Developer ID identity, timestamp, notarization, stapling, Gatekeeper and clean download testing. For App Store distribution, first assess App Sandbox access to process counters, registry fields, loopback and legacy history migration. Record capabilities lost and fallback UX. Use the installed signing and packaging skills for the chosen channel. See [Apple distribution guidance](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases) and [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

Publish no build until the lead records test matrix, known issues, reader versions, migration recovery, artifact digest and sign-off. Roll back only to a compatible reader. Never lower a schema version manually. Credential use, submissions, upload and public release require separate authorization.

## Current local build

[Milestone evidence](milestones/M3-M8.md) covers the packaged demo, temporary v1 stores, rollback, profile measurements and remaining device checks. Foreground collection and CPU panels default off. Retention is manual with a confirmation dialog. Deleting older history preserves active sessions, boundary-spanning sessions and ungrouped legacy observations. An older app can still read its v1 tables but will omit the new context.

The 15 December 2026 arm64 candidate was built locally on macOS 27.2.1 using Xcode 27.0. Checked bundle ID `com.anmolmathur.mac-unplugged`, minimum macOS 15.0, version 0.2.0 (2), executable, icon and ad hoc signature. No Developer ID or team identity is configured. The archive contains only the executable, icon, plist and signature. Rebuilding can change the digest.

`dist/mac-unplugged-0.2.0-arm64.zip` SHA-256 `026fa80bd3b107b3d9e49142c297dbc9a80e467b9f9a90a8c1cf5ac6f565b99e`
