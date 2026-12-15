# mac-unplugged

mac-unplugged is a macOS menu bar app for seeing how much power your Mac is drawing, how long the battery may last, and which processes were active during a fast-draining stretch. It keeps connected and unplugged sessions locally so you can revisit a charging pause or a drain spike after relaunch.

![mac-unplugged showing a synthetic battery history](docs/milestones/M3-M8/Today.png)

## Run it

Requires macOS 15 or later and Xcode 16 or later. The process-energy collector targets Apple silicon. This project was developed on an Apple silicon Mac. Quit any older recorder before launching live mode.

```sh
./scripts/build-app.sh
open "dist/mac-unplugged.app"
```

Recording starts at launch. Open the battery menu and choose **Show Today** to return to the dashboard. Closing a window leaves recording active. Use **Quit mac-unplugged** to stop.

| Page | What to look for |
|---|---|
| Today | Current charge, screen time, battery used while unplugged, projected life and the hourly timeline |
| [Usage](docs/milestones/M3-M8/Usage.png) | Day, week or month. Compare screen-on and screen-off battery loss, active and idle time, energy, temperature peaks and optional app activity. Export totals without app names or session IDs by hour or day |
| [Performance](docs/milestones/M3-M8/Performance.png) | Recent W, mA and V, time to target, comparable charging sessions and runtime under different usage patterns |
| [Health](docs/milestones/M3-M8/Health.png) | OS capacity, cycle count, reference capacity and experimental estimates. Only enter a design reference verified for the installed battery |
| [Sleep](docs/milestones/M3-M8/Sleep.png) | Recorded sleep, wake events and charge change when both endpoints were observed |
| Sessions | Filter dates and sources, load older sessions, inspect intervals, compare completed discharges and export readings |
| Settings | Choose a theme, configure reminders, show the [floating monitor](docs/milestones/M3-M8/Monitor.png), opt into app time or remove older history |

Screen-on time counts observed awake intervals with a display on. A display can be on without anyone using it. App time is optional and stores the frontmost name locally. The associated drain covers the whole Mac during that time. The app does not collect keystrokes, window titles or screen contents.

To try the same workflow with synthetic data, run the following command after building.

```sh
open -n "dist/mac-unplugged.app" --args --demo
```

In **Sessions**, select the 30-minute connected session. Look for the 0 W pause, −3 W drain and return to +12 W. Select the interval ending at the missing reading to see unavailable energy. One connected row has a single observation. Select the in-progress unplugged session and compare process rankings before and during the dip. Demo history is isolated in memory. You can also open `Package.swift` in Xcode and run the `mac-unplugged` scheme on **My Mac**.

## Charge reminders

Choose **Charge reminder** in the menu or history, set a target (default 80%) and turn on **Notify at target**. The packaged app asks for notification access. Sound, local quiet hours and the menu percentage are separate choices. Reminders cannot stop charging.

The app needs to see a rise from below the target on external power. It skips startup above target and sends at most once until it observes an unplug and reconnection below target. Settings and reminder state stay beside the selected history database in a file ending in `.reminders.json`.

Try the [simulated reminder](docs/milestones/M2/preview.png) without requesting permission or sending notifications.

```sh
open -n dist/mac-unplugged.app --args --demo-preview
```

## How to read the measurements

- **Battery power** is voltage multiplied by signed battery current. Negative watts indicate energy leaving the battery and positive watts indicate energy entering it. These readings cannot measure wall input. Power source and charging status are tracked separately.
- **macOS estimates** come from the system. **Projected life** uses recent discharge once a continuous window has at least ten minutes and a two-point drop. Historical scenarios need three qualifying sessions in the last 30 days. Changing workload or charge taper can alter the result. Capacity in mAh and temperature depend on the readings the Mac exposes.
- **Maximum capacity** is a daily health reading from System Information. Charge percentage is the current state of charge. Cycle count comes from the battery controller.
- **Measured energy** integrates consecutive readings no more than 90 seconds apart. Missing readings and gaps are excluded. The average uses only measured time, including valid zero watts. Coverage is measured time divided by the selected span. The charging flag can be known even when watts are missing. “Not charging” includes pauses and full batteries. The cause is unknown.
- **Estimated process energy** uses changes in macOS task energy counters for readable processes under your user account. Short-lived tasks can fall between samples, some helpers appear separately, and display and other system consumption contribute to the battery reading. Use the ranking to investigate correlations.

History is stored in `~/Library/Application Support/mac-unplugged/history.sqlite`. Existing Battery Session installations continue using their original history if a new database does not exist. Quit Battery Session before starting mac-unplugged. Recording runs while the app is open and the Mac is awake. Sleep, quit, an unknown source, a lost observation or invalid timing can split a session. Disconnects between readings can go undetected. Older ungrouped external readings remain untouched. **Export intervals…** on an unplugged session writes timestamps as elapsed seconds and includes session IDs and watt readings for the selected session. The export excludes process names.

## Optional reports

- **[Session comparison API](reporting/README.md)** uses Node.js 24 and a read-only local database connection. Comparison works offline by default. To use the API instead, start it and choose **Use optional local Node service** under **Compare completed sessions**.
- **[PySpark analytics](analytics/README.md)** groups exported intervals and calculates measured duration, watt-hours, and average discharge. Swift and Spark share a synthetic fixture.

## Verify

```sh
./scripts/check-fast.sh
./scripts/check-full.sh
./scripts/run-demo.sh
```

See the [verification handbook](docs/testing.md) for prerequisites, isolated screenshots and hardware checks. For an optional live check on a Mac laptop, leave the app open during a normal unplugged session, then repeat with a sustained CPU-heavy workload. Check that the charge and power state match macOS, the charts show both sessions, and a readable CPU-heavy process rises in the relevant interval. Verify that sleep or plugging in completes the session and relaunch preserves the history.

### Peer test tasks

Use these prompts with two Mac users. After each session, record one observed problem, its reproduction steps, and a concrete acceptance test in a GitHub issue. These sessions are pending.

1. **Unplugging before leaving.** Find how long the battery should last and whether it is still charging. Explain what you would do if the app displays an unavailable reading.
2. **Investigating fast drain.** Pick the heavier synthetic session. Find the high-draw interval, name one process you would investigate, and explain what the ranking can tell you.
