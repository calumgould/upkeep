# Upkeep

Upkeep puts local projects and dependency reports in the Mac menu bar. It refreshes automatically and shows problems first. It has no Dock icon.

## Get started

1. Open Upkeep from your Applications folder. Click the curved arrow in the menu bar.
2. Click **Add Project** (⌘N). Choose a local folder.
3. Check the project name. To add a logo, click **Choose Logo…**.
4. Check the suggested preset or choose **Local only**. Leave **Batch report** at **None** unless you want to link a report. Click **Add Project**.
5. Select the project. Click **Open in Editor** (⌘O) to open the folder.

The dashboard starts empty. Upkeep doesn’t search your Mac for projects or add projects from reports. Adding a folder doesn’t schedule any checks.

Click **Edit Project** (⌘E) to rename the project, change the folder, replace the logo or change the report. Click **Save** to keep your changes. **Cancel** discards them. Each name, folder, repository and batch report ID can appear only once on the dashboard.

Choose **Remove…** to remove a project and its review notes. Upkeep keeps your files and report history. If you remove the last project, the dashboard stays empty.

## Local profiles

Press ⌘, on the dashboard to open **Settings**. Under **Local profile**, choose **New…** to create a folder for an empty profile. Choose **Open…** to switch to an existing profile folder. Check any external reports folder or editor before you approve it. Finish any project edit or dry run before you switch.

Each profile has its own projects, logos, prompts, editor and report links. Upkeep remembers the last profile on this Mac. Keep these files private:

- `~/Library/Application Support/Upkeep/Default/` is the first profile folder.
- `Upkeep.json` in the profile holds your settings and a small PNG copy of each logo.
- `reports/` in the profile is the default location for reports.
- `~/Library/Application Support/Upkeep/active-profile.json` records your profile choice and the external locations you approve.

Use a local folder, not a link or network drive. If the profile moves or its external locations change outside Upkeep, open it again in **Settings**. Upkeep doesn’t import an old `projects.json` file automatically.

### Logos

Choose a local PNG, JPEG or simple SVG. Upkeep doesn’t upload the image or change the original. It keeps the proportions and saves a copy up to 128 pixels per side. Without a logo, the project shows its first letter.

PNG and JPEG files can be up to 4 MB. SVG files can be up to 512 KB. Use images up to 4096 pixels per side. For SVG, use static shapes with solid colours. Export a PNG for more complex artwork.

### Editor and login

Upkeep asks macOS which app opens a source or project file, such as `src/main.tsx` or `Package.swift`. If the app supports folders, Upkeep opens the local folder in it. You see your own files, not the proposed changes.

If Upkeep can’t find a suitable app, choose an editor. In **Settings**, use **Editor → Choose…** to set one for this profile. **Reset** restores the macOS default. Neither action changes system defaults.

**Open Upkeep at login** is off by default. It starts only the menu bar app. If macOS asks for approval, allow Upkeep in **System Settings → Login Items**.

## Choose a check preset

When you add a folder, Upkeep reads only its top-level `package.json` to suggest a preset. It skips links and files over 512 KiB. It doesn’t read Git settings or run local code. You can change the suggestion before you save.

- **Local only** keeps the editor and reports available without manual checks. Upkeep suggests this for unknown or unsupported projects.
- **React app** checks dependency updates and npm advisories. It runs available type checks, lint, formatting checks, tests and the web build.
- **React Native (Expo)** checks updates, advisories and available validation scripts without a native build. It compares the offline Expo check with public SDK 57 metadata. It doesn’t test a device or upgrade the SDK.

You can save any preset without a runner. Only the approved profile can start checks. Adding a repository never enables publishing or adds it to the quarterly schedule.

### Check one project

1. In **Edit Project**, choose an app type. Enter the exact GitHub repository name under the owner shown. Omit the owner, URL and `.git` suffix. Click **Save**.
2. Start Docker Desktop. Check that Pi uses your enrolled personal Codex account.
3. Select the project. Click **Check project…**. Check the owner, repository, `main` branch and review guidance.
4. Click `Confirm dry run`. Look for the result under **Run history**. Keep Upkeep open until it saves the report.

The runner checks GitHub `main`, not your local changes. It reads public package data and runs project scripts offline in separate Docker environments for the baseline and proposal. It never pushes, opens pull requests or changes the schedule during a project check.

New repositories need a standalone app with a plain `package.json`, public npm packages and a Yarn 4 `yarn.lock` file.

- Set `.nvmrc` to `24`, `24.21.0`, `26` or `26.15.1`.
- Set `packageManager` to `yarn@4.18.1` or `yarn@4.19.0`. You can append the verified Corepack `+sha224.` or `+sha512.` hash for that exact version.
- Set `nodeLinker: node-modules` in `.yarnrc.yml`.

The runner can block unsupported scripts, dependency controls, workspaces and Yarn configurations. Missing public version ranges for installed packages on the Expo SDK 57 list also block the check. A nonzero script exit requires review. A Docker failure or timeout blocks the check. Existing scheduled repositories keep their approved checks and pins when the preset matches.

### Add review guidance

- In **Settings → Review prompts**, choose an app type. Edit the base prompt or click **Reset to Default**. Click **Save Prompts**.
- In **Edit Project → Review guidance**, add project notes. Select **Effective prompt** to preview the combination.
- Use plain text up to 2,000 UTF-8 bytes per field. Don’t include secrets. Personal Codex receives review guidance and proposal metadata. GitHub doesn’t receive the guidance.

The runner always applies the required safety checks and independent review to proposals. Custom guidance adds a separate review. It can flag more concerns but can’t relax those checks or change publication permissions.

The quarterly job reads guidance only from `~/Library/Application Support/Upkeep/Personal/Upkeep.json`, even when another profile is open. It uses the approved preset for each target and matches notes by repository, not project name. Changing a preset affects manual checks only. Removing a project removes its notes, not its scheduled checks or the base prompt.

## Link and read reports

1. In **Settings → Reports**, click **Choose…** to select an existing reports folder. **Reset** selects the profile’s own `reports/` folder.
2. Return to the dashboard. Press ⌘R to refresh.
3. Select a project. Click **Edit Project**. Choose a **Batch report** ID and click **Save**.
4. Select the project for the latest results. Press ⌘Y on the dashboard for **Run history**.

Upkeep lists IDs from JSON files in run folders. For example, `trial-1800000000000/sample.json` lists `sample`. Use letters or digits from the ASCII set for the first character. The rest can also include dots, underscores and hyphens. Upkeep reads the reports you link, including past links in the same folder. Each reports folder keeps its own links. Upkeep never writes to an external reports folder.

- `project-<milliseconds>` identifies a single dry run. Upkeep saves the result under the profile’s own `reports/` folder. It keeps the latest result for each project on the dashboard.
- `trial-<milliseconds>` identifies a batch dry run. The 13 digits give its start time.
- `YYYY-Qn` identifies a live run. Upkeep shows when the folder last changed.
- The report’s `repo` must match the ID. Its `live` flag and any live `quarter` must match the folder.

**Checks** compares baseline and proposal results. A test script can pass without reporting a test count. A failed check in a live run can still lead to a pull request. **Updates** lists proposed and deferred updates. **Security** shows unresolved npm advisories. Missing results don’t mean the audit found no advisories. **Show report** reveals the JSON file in Finder.

Press ⌘[ to go back or ⌘1 to return to the dashboard. The shortcuts work while the panel is open.

## Optional maintenance runner

Most profiles need no runner. The approved Personal profile needs a verified local integration and the runner’s reports folder. Copying the profile elsewhere doesn’t grant access. Upkeep checks `integration.json` against a digest in [Maintenance.swift](Sources/Upkeep/Maintenance/Maintenance.swift). It verifies Node, the runner scripts, the private policy and the scheduled command before each run. Project settings can’t change the runner’s targets, command or permissions.

For this integration, history includes every expected target. Upkeep checks published links against the verified owner and targets. Without a verified integration, Upkeep doesn’t offer GitHub links or mark pushes as successful.

The separate macOS job runs at 18:00 local time on 1 January, 1 April, 1 July and 1 October. It can start after wake or login if the Mac misses a run. Quitting Upkeep doesn’t stop the job. Upkeep doesn’t install or change it.

A dry run uses Docker, GitHub, package services and your enrolled personal Codex account. It may refresh your sign-in. It saves private reports without editing projects, pushing changes or opening pull requests.

1. Start Docker Desktop. Check that Pi uses your enrolled personal Codex account.
2. Click **Batch dry run…**. Check the target list. Click **Cancel** to leave without starting any checks.
3. Click `Confirm dry run` only if you want to start the runner.
4. Check the date and reports. If the runner fails early, **Last run** can still show an earlier run.

Upkeep checks the job, Node and runner before it starts a dry run. A recent **Running** report in the latest batch or a live alert blocks a dry run. A project check doesn’t clear batch or live alerts. After two hours without an update, Upkeep marks that report **Interrupted**. If a live run stops unexpectedly, check GitHub before you try again.

## Build and test locally

Use macOS 27 and Xcode 27.3 with Swift 6.4. Run these commands from the project folder:

```sh
xcrun swift-format lint --strict --recursive Package.swift Sources Tests Tools
swift test -Xswiftc -warnings-as-errors
./build.sh
```

These checks don’t start maintenance. The script builds and signs `.build/Upkeep.app` locally. To install it, quit Upkeep first. Copy the app to `~/Applications/` in Finder. Open the installed copy:

```sh
open "$HOME/Applications/Upkeep.app"
```
