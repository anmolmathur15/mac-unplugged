---
name: mac-unplugged-ui-review
description: Inspect mac-unplugged menu, dashboard and chart behavior using the isolated demo and accessibility checks.
---

# mac unplugged ui review

Use paths relative to the repository root.

1. Read docs/design-system.md. Use the installed SwiftUI and window-management guidance when applicable. Run scripts/run-demo.sh or the one-shot capture in docs/testing.md. Verify the Demo data label before sharing a screenshot.
2. Follow the selected session through the drop in signed W. Change interval and check the ranking, sign, charge scale and units. Check menu popover, reopening, empty and missing states when available. Inspect minimum width, contrast, keyboard focus and spoken summaries.
3. Return reproduction steps with dimensions, observed versus expected values, severity and checks still pending. If capture is blank or live, withhold it and diagnose the launch arguments. A single screenshot cannot verify interaction or accessibility.
