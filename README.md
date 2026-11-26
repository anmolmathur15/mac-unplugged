# mac-unplugged

mac-unplugged is a macOS menu bar app for seeing how much power your Mac is drawing, how long the battery may last, and which processes were active during a fast-draining stretch. It records unplugged sessions locally, so you can go back and inspect a spike after it happens.

![mac-unplugged showing a synthetic battery history](docs/demo.png)

## Run it

Requires macOS 15 or later and Xcode 16 or later. The process-energy collector targets Apple silicon. This project was developed on an Apple silicon Mac.

```sh
./scripts/build-app.sh
open "dist/mac-unplugged.app"
```

Open the battery item in the menu bar and choose **Open Battery History**. Recording starts at launch. Unplug to start a session, and plug in to complete it. In the history window, select a session and choose an interval to see estimated process energy alongside its battery power.

To try the same workflow with synthetic data:

```sh
open -n "dist/mac-unplugged.app" --args --demo
```

Select the newer session and look for the drop in the battery power trace around the middle. Select an interval from that stretch, then compare the process ranking with an interval before the spike. Demo history is isolated in memory. You can also open `Package.swift` in Xcode and run the `mac-unplugged` scheme on **My Mac**.

## How to read the measurements

- **Battery power** is voltage multiplied by signed battery current. Negative watts indicate discharge and positive watts indicate charging. Power source and charging status are tracked separately.
- **Time remaining or to full** comes from macOS and updates with workload and charging conditions. Capacity in mAh and temperature depend on the readings the Mac exposes.
- **Maximum capacity** is a daily health reading from System Information. Charge percentage is the current state of charge. Cycle count comes from the battery controller.
- **Measured energy** integrates consecutive readings no more than 90 seconds apart. Missing readings and gaps are excluded. The average uses only the measured interval duration.
- **Estimated process energy** uses changes in macOS task energy counters for readable processes under your user account. Short-lived tasks can fall between samples, helpers appear separately, and display and other system consumption contribute to the battery reading. Use the ranking to investigate correlations.

History is stored in `~/Library/Application Support/mac-unplugged/history.sqlite`. Existing Battery Session installations continue using their original history if a new database does not exist. Quit Battery Session before starting mac-unplugged. Recording runs while the app is open and the Mac is awake. **Export intervals…** writes timestamps as elapsed seconds and includes session IDs and watt readings for the selected session. The export excludes process names.

## Optional reports

- **[Session comparison API](reporting/README.md)** uses Node.js 24 and a read-only local database connection. Start it, then use **Compare completed sessions** in the Mac app.
- **[PySpark analytics](analytics/README.md)** groups exported intervals and calculates measured duration, watt-hours, and average discharge. Swift and Spark share a synthetic fixture.

## Verify

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
"dist/mac-unplugged.app/Contents/MacOS/mac-unplugged" --probe
```

On a Mac laptop, leave the app open during a normal unplugged session, then repeat with a sustained CPU-heavy workload. Check that the charge and power state match macOS, the charts show both sessions, and a readable CPU-heavy process rises in the relevant interval. Verify that sleep or plugging in completes the session and relaunch preserves the history.

### Peer test tasks

Use these prompts with two Mac users. After each session, record one observed problem, its reproduction steps, and a concrete acceptance test in a GitHub issue. These sessions are pending.

1. **Unplugging before leaving.** Find how long the battery should last and whether it is still charging. Explain what you would do if the app displays **Calculating**.
2. **Investigating fast drain.** Pick the heavier synthetic session. Find the high-draw interval, name one process you would investigate, and explain what the ranking can tell you.
