# Upkeep

Upkeep shows maintenance reports and the next quarterly run in the Mac menu bar. It has no Dock icon.

## Build and install

Use macOS 27 and Xcode 27.3 with Swift 6.4. Run these commands from the project folder:

```sh
xcrun swift-format lint --strict --recursive Package.swift Sources Tests Tools
swift test -Xswiftc -warnings-as-errors
./build.sh
```

The script builds `.build/Upkeep.app` and signs it locally.

1. Quit Upkeep if it’s running.
2. Copy `.build/Upkeep.app` to Applications.
3. Open Upkeep from Applications.
4. Click the Upkeep icon in the menu bar.

Press ⌘R to refresh reports, ⌘Y for run history or ⌘, for settings. **Open Upkeep at login** is off by default. It starts the app, not the quarterly schedule.

## Read a report

Select a project to compare the original checks (baseline) with the proposed changes. **Updates** lists proposed and deferred updates. **Security** lists unresolved findings. A missing security result doesn’t mean the checks found no issues.

**Show report** reveals the JSON file in Finder. **Open in Zed** opens the existing local project folder, not the proposed changes.

Upkeep reads private reports from `~/Library/Application Support/Personal App Maintenance/reports/`. Each run has a folder with one JSON file per project:

- Dry runs use `trial-<milliseconds>`. The folder name gives the start time.
- Live runs use `YYYY-Qn`. Upkeep shows the time the folder last changed.

Upkeep marks a run as interrupted if its report shows no progress for more than two hours. If a live run may have published changes, check GitHub before you retry.

## Start a dry run

1. Check that Docker Desktop is running.
2. Check that Pi uses your enrolled personal Codex account.
3. Click **Start dry run…**.
4. Check the project list before you click **Confirm dry run**.

The runner checks Canasta Stats, Portfolio, Chessy and Daybook. It reads GitHub and package data, runs checks in Docker and saves private reports. It may refresh your sign-in. It doesn’t edit your projects, publish changes or change the schedule.

Upkeep checks the loaded LaunchAgent, Node and the approved runner snapshot before it starts the runner with `--dry`. If the setup changes, review the pins in [Maintenance.swift](Sources/Upkeep/Maintenance/Maintenance.swift). Upkeep doesn’t install or repair the runner.

## Add a project to the dashboard

Add an entry to `Project.all` in [Projects.swift](Sources/Upkeep/Projects.swift):

```swift
Project(id: "my-app", name: "My App", path: "apps/my-app"),
```

Use a unique repository ID that matches the report filename without `.json`. Paths start at `~/Documents/personal/`.

For a custom icon, put a PNG in `Resources/`. Add `icon: "MyApp.png"` to the entry. Otherwise, Upkeep uses the first letter of the project name.

Rebuild and replace the app. This list controls the dashboard and the folders that Zed opens. It doesn’t change which projects the runner checks.
