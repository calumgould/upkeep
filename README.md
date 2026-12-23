# Upkeep

Upkeep puts local projects, dependency reports and the next maintenance date in the Mac menu bar. It has no Dock icon. It refreshes automatically and shows problems first.

## Open and test the installed app

Open Upkeep from your Applications folder, or run this command in Terminal:

```sh
open "$HOME/Applications/Upkeep.app"
```

To test the app without starting maintenance:

1. Click the curved arrow in the menu bar. Press ⌘R to refresh now.
2. Click **Add Project** (⌘N). Choose a local test folder. Leave **Report** set to **None**. Click **Add Project** to save.
3. Select the new project. Click **Edit Project** (⌘E). Change its name and click **Save**.
4. Return to the dashboard. Quit Upkeep with ⌘Q. Open it again. Check that the new name is still there.
5. Select the test project. Click **Open in Editor** (⌘O). Check that the editor opens the folder you chose.
6. In Upkeep, select **Edit Project → Remove…**. Click **Remove**. Check that the folder still exists.
7. On the dashboard, press ⌘Y for **Run history**. If reports exist, select a run and a project.
8. Compare **Baseline** with **Proposal**. Check **Updates** and **Security**. Press ⌘1 to return to the dashboard.
9. If **Start dry run…** is available, click it. Click **Cancel** to leave without starting the runner.

The shortcuts work while the panel is open. On the dashboard, press ⌘, for **Settings**. On other pages, press ⌘[ to go back.

## Manage projects

On first use, Upkeep shows the project IDs it finds in the runner’s reports. It doesn’t search your Mac for folders. If you have no reports, start with **Add Project**.

- **Add Project** uses the folder name and links a matching report ID. If the ID already has a row without a folder, Upkeep links that row.
- **Edit Project** lets you rename a project or select **Choose Folder…** if the folder moves. Change **Report** to select another ID or **None**.
- Each folder, name and report ID can appear only once. A folder without a report is a local shortcut, not a failed check.
- **Remove…** removes the project from the dashboard only. If you remove the last project, the list stays empty.

Your choices don’t change any project files, runner permissions or scheduled checks. **Last run** and **Run history** cover all projects the runner checks, even after you remove one from the dashboard.

Upkeep saves project details and your editor choice on this Mac in `~/Library/Application Support/Upkeep/projects.json`. Keep this file private. If Upkeep can’t read it, check its contents and permissions before you reopen the app.

## Open a project

Select a project with a linked folder. Click **Open in Editor** (⌘O). Upkeep asks macOS for the default app for a source or project file, such as `src/main.tsx` or `Package.swift`. If that app supports folders, Upkeep opens the local folder in it. You see your own files, not the proposed changes.

If Upkeep can’t find or open a suitable app, choose an editor. Upkeep remembers it for all projects. In **Settings**, use **Choose…** to set an editor or **Reset** to use the macOS default. These choices don’t change system defaults.

## Read the results

**Checks** shows the test results and the runner’s decision separately. A failed check can still lead to a pull request. Reports don’t contain the full warning messages. Upkeep shows the warning codes or affected checks when available.

**Updates** lists proposed and deferred updates. **Security** shows unresolved npm advisories for the proposal, or for the baseline if the runner only checked that stage. A dry run doesn’t change your dependencies. Missing results don’t mean the audit found no advisories.

**Show report** reveals the JSON file in Finder.

Keep the reports private. Upkeep reads them from `~/Library/Application Support/Personal App Maintenance/reports/`:

- `trial-<milliseconds>` identifies a dry run. The folder name gives its start time.
- `YYYY-Qn` identifies a live run. Upkeep shows when the folder last changed.

Upkeep blocks a new dry run if the latest run or a live alert shows **Running**. The report may be out of date. Upkeep marks a project as **Interrupted** if its report still says **Running** after more than two hours without an update. The runner prevents overlapping runs.

If a live run stops unexpectedly, check GitHub for a commit, pull request or deployment before you try again.

## Schedule and login

The [maintenance runner](https://github.com/calumgould/agent-config/tree/main/skills/calum-personal-maintenance) runs separately from Upkeep. Its macOS job starts at 18:00 local time on 1 January, 1 April, 1 July and 1 October. If your Mac misses a run, the job can start when the Mac wakes or you log in.

**Open Upkeep at login** is off by default. It starts only the menu bar app. If macOS asks for approval, allow Upkeep in **System Settings → Login Items**. Quitting Upkeep doesn’t stop the scheduled job.

## Optional: test the runner end to end

This test uses external services. The runner reads GitHub, npm and Expo data. It runs checks in Docker and sends limited review data to your personal Codex account. It may refresh your sign-in. It saves private reports without editing your projects, publishing changes or changing the schedule.

1. Start Docker Desktop with the local `desktop-linux` context.
2. Check that Pi uses your enrolled personal Codex account.
3. Click **Start dry run…**. Check the four repository IDs in the panel.
4. Click `Confirm dry run` only if you want to start these checks.
5. After the run, check its date and all four project reports. If the runner fails before it writes a report, **Last run** can still show an earlier run.

Upkeep checks the scheduled job, Node and the installed runner before it starts a dry run. If the setup changes, review the expected versions and paths in [Maintenance.swift](Sources/Upkeep/Maintenance/Maintenance.swift). Upkeep doesn’t install or repair the runner.

## Build and test locally

Use macOS 27 and Xcode 27.3 with Swift 6.4. Run these commands from the project folder:

```sh
xcrun swift-format lint --strict --recursive Package.swift Sources Tests Tools
swift test -Xswiftc -warnings-as-errors
./build.sh
```

These checks don’t start maintenance. The build script signs `.build/Upkeep.app` locally. To install it, quit Upkeep first. Copy `.build/Upkeep.app` to `~/Applications/` in Finder. Open the installed copy as shown above.
