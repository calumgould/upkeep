# Upkeep

Upkeep is a Mac menu bar app for opening local projects, checking dependency updates and reviewing reports. **Automation starts off.** Enabled projects share one schedule on this Mac. Each project has its own publishing policy.

## Build and test

Upkeep runs on macOS 15 or later. Use Xcode 27.3, Node 24.21.0 and Corepack. Xcode checks the standard nvm and Homebrew locations for Node.

From the repository root, install the engine dependencies once:

```sh
(cd Engine && corepack yarn install --immutable)
```

Open `App/Upkeep.xcodeproj` in Xcode. Select the **Upkeep** scheme and **My Mac**. Press ⌘R to build and run the app. Press ⌘U to run the Swift tests without starting the app.

Xcode runs the Yarn build in `Engine/` on every build. It checks the TypeScript types, bundles `index.mjs` and `codex.mjs`, and signs the app locally. You don’t need a development team.

To build and test from Terminal, run these commands from the repository root:

```sh
xcodebuild -project App/Upkeep.xcodeproj -scheme Upkeep -destination 'platform=macOS' \
  -configuration Release -derivedDataPath App/DerivedData build
xcodebuild -project App/Upkeep.xcodeproj -scheme Upkeep -destination 'platform=macOS' \
  -configuration Debug -derivedDataPath App/DerivedData test
(cd App && xcrun swift-format lint --strict --recursive Upkeep UpkeepTests)
(cd Engine && corepack yarn lint && corepack yarn format:check && corepack yarn test)
```

The tests use temporary folders and simulated responses. You don’t need an account or a project.

**Before upgrading**, disable automation for every project in every profile. After you replace the app, run a new trial for each project you want to enable.

To install the Release build from Terminal, quit any running copy. In Finder, copy `App/DerivedData/Build/Products/Release/Upkeep.app` to `~/Applications/`. Open the app there before you enable automation.

See the [engine guide](Engine/README.md) for development checks, supported project files, tool discovery and troubleshooting.

## Get started

1. Click the curved arrow in the menu bar. Upkeep has no Dock icon.
2. Click **Create Profile…**. Choose a new folder on this Mac and click **Create**.
3. Click **Add Project…** (⌘N). Choose the project folder, not the profile folder.
4. Check the name and **Project type**. Choose **Local only** if you just want to open the folder.
5. Click **Add Project**. Select your project and click **Open in Editor** (⌘O).

A new profile starts empty. Upkeep doesn’t search your Mac for projects. Adding a project doesn’t schedule checks or allow publishing.

Right-click or Control-click the Upkeep icon in the menu bar for **History** (⌘Y), **Refresh Reports** (⌘R), **Settings…** (⌘,) and **Quit Upkeep** (⌘Q). The shortcuts work while the panel is open. Until you choose a profile, only **Quit Upkeep** is available.

### Profiles and local files

Upkeep remembers your last profile. To switch, finish any edit or check. In **Settings** (⌘,), choose **Create Profile…** or **Open Profile…**. To open a profile, select the folder that contains `Upkeep.json`. Check the editor path before you approve it.

Choose a local folder, not a link or network drive. Keep these files private:

- `Upkeep.json` stores the projects, logos, review prompts and editor for that profile.
- `reports/maintenance-<id>/` contains `report.md`, `report.json` and, when available, `change.diff`.
- `~/Library/Application Support/Upkeep/active-profile.json` records your profile choice and the editor you approved.
- `~/Library/Application Support/Upkeep Service/` holds the shared schedule, approvals and maintenance history. A profile or report file can’t grant permission to publish.

If you change the editor outside Upkeep, open the profile again. Disable schedules before moving the app or profile.

### Projects, logos and editor

Choose **Edit Project…** (⌘E) to change the name, folder, logo, project type, repository or review notes. Each project needs a unique name. Projects can’t share a folder or repository. **Remove Project…** removes the project and notes from Upkeep. It keeps your files and report history.

Use **Choose Logo…** to import a local PNG or JPEG up to 4 MB, or a simple SVG up to 512 KB. Use at most 4096 pixels per side. For SVG, use static shapes with solid colours. Upkeep stores a copy up to 128 pixels per side. Transparent logos have no background. Solid black or white marks on transparent backgrounds adapt to light and dark mode. Upkeep doesn’t upload the image or change the original.

Upkeep asks macOS which app opens a source or project file, such as `src/main.tsx` or `Package.swift`. If the app supports folders, Upkeep opens your local folder in it. You see your own files, not the proposed changes.

In **Settings**, use **Editor → Choose…** to set an editor for this profile. **Reset** restores the macOS default. Neither action changes system defaults.

**Open Upkeep at login** starts only the menu bar app. It’s off by default. If macOS asks for approval, allow Upkeep in **System Settings → Login Items**.

## Prepare for maintenance

Local projects don’t need maintenance tools. For previews and automation, use a GitHub repository you own with `main` as the default branch. Upkeep checks GitHub, not your working folder. It doesn’t support repositories that belong to an organisation.

Install and configure these tools yourself. Upkeep doesn’t install them:

- Stable Node 24.12 or later in the 24.x series, or Node 26.x. Node runs the bundled JavaScript and provides SQLite.
- GitHub CLI 2.40 or later in the 2.x series. Sign in to `github.com`.
- Docker Desktop with Docker CLI 24 or later and the local `desktop-linux` context.
- Pi 1.11.x from a global npm installation, with a matching `pi-ai` version. Sign in with Codex OAuth. Upkeep doesn’t use a paid API key as a fallback.
- The project’s verified Yarn release in the local Corepack cache.

Open **Settings → Maintenance tools** to see which tools Upkeep uses. Upkeep searches standard system and Homebrew locations, plus versioned Node folders under `~/.nvm/versions/node/`. It accepts Homebrew links to the matching Cellar installations. It ignores shell startup files, your shell’s `PATH` and project settings when choosing executables.

Tools must belong to you or root. Other users must not have write access to the files. Upkeep allows the macOS admin group to write to Homebrew directories and the root-owned `/Applications` folder. If Node fails verification, check its version, location and permissions. Use a native binary, not a shell wrapper.

Upkeep checks the signed bundle before it starts the service. A trial records the selected tools and bundled scripts. If either changes, disable affected schedules and run new trials. The scheduled job checks the approved Node path and digest before starting Node.

### Choose a repository

In **Add Project…** or **Edit Project…**, enter the repository name without the owner, URL or `.git` suffix. Or click **Browse…** in the signed app. Browsing needs only Node and GitHub CLI.

**Browse…** loads public and private repositories owned by the current GitHub CLI account. Upkeep lists active repositories with `main` as the default branch, excluding forks. Search runs on your Mac. Upkeep doesn’t save the list or enable automation.

Click a repository to fill in its name, or select it with the keyboard and press Return. Click **Add Project** or **Save** to keep the change.

### Project requirements

When you add a folder, Upkeep reads its top-level `package.json` to suggest a project type. It skips links and files over 512 KiB. It doesn’t read Git settings or run local code. Choose another type from the menu or click **Detect** to check the folder again.

- **Local only** opens the local folder without update checks.
- **React app** checks updates and npm advisories. It runs supported type checks, lint, formatting checks, tests and a web build when available.
- **React Native (Expo)** also checks Expo compatibility. See the [supported versions](Engine/README.md#project-requirements). Upkeep doesn’t build a native app, test a device or upgrade the SDK.

Use public npm packages, a Yarn 4 lockfile and `nodeLinker: node-modules` in `.yarnrc.yml`. The project’s `.nvmrc` selects a verified container image, not the Node installation on your Mac. Supported values are `24`, `24.21.0`, `26` and `26.15.1`. Set `packageManager` to `yarn@4.18.1` or `yarn@4.19.0`. Upkeep verifies the Yarn binary against the digest for that release.

Unsupported scripts, workspaces, dependencies, deployments or Yarn settings can block a check. Publishing needs supported validation scripts, a full Jest or Vitest suite and a web build or Expo checks. The same suite must pass on the baseline and proposal without skipped tests. Use **Reports only** if Upkeep can’t verify a full suite. A trial can still fail if Upkeep can’t check the project safely.

### Review guidance

- In **Settings → Review Prompts**, choose a project type. Edit the base prompt or click **Reset to Default**. Click **Save Prompts**.
- In **Edit Project → Review guidance**, add project notes. Click **Preview** to see the prompt with your notes.
- Use plain text up to 2,000 UTF-8 bytes per field. Don’t include secrets. Codex receives review guidance and proposal metadata. GitHub doesn’t receive the guidance.

Expand **Review checklist** during setup to read the base instructions and project notes. Upkeep adds review topics from the dependencies on GitHub `main`. For example, Vite adds plugin, production build and asset checks. Expo Router adds deep links and navigation state. Reports list these topics under **Review focus**. They guide the review, not extra commands or device tests.

Scheduled checks use the saved guidance for the project’s profile. Custom guidance adds a review. It can flag more concerns but can’t relax required checks, replace independent review or change publishing permissions.

Upkeep uses Pi’s Codex connection automatically. It doesn’t start an interactive session or run Pi subagents. The reviewer receives dependency and test evidence, not source files or command logs. Upkeep runs the checks and controls publishing.

## Preview updates

1. In **Edit Project…**, select the project type and repository. Click **Save**.
2. Start Docker Desktop. Select the project and click **Preview Updates…**.
3. Check the repository and click **Start Preview**. Keep Upkeep open until the report appears.

Upkeep reads public package data and runs project scripts offline in separate Docker environments for the baseline and proposal. A preview never pushes changes, opens a pull request or changes a schedule.

## Enable automation for one project

1. Start Docker Desktop. Keep it available for scheduled checks.
2. Open **Automation**. If necessary, click **Edit Project…** to select the project type and repository.
3. Click **Set Up…**. Choose a publishing policy. Start with **Reports only**.
4. Check the repository and click **Run Trial**. A trial checks the remote project without publishing or scheduling changes.
5. Review the results and click **Enable Automation**. **Cancel** leaves the project off.

Upkeep checks the signed-in accounts automatically. Repeat setup for each project you want to enable. If activation fails, refresh with ⌘R. If the project is still off, run another trial.

### Schedule and publishing

The default is **Quarterly** at 18:00 on 1 January, 1 April, 1 July and 1 October. **Monthly** runs on the first day of the month. **Weekly** runs on Monday. All times use the Mac’s local time.

Open **Automation → Change…** to set the frequency and time. **Save Schedule** applies the next due time to all enabled projects across all profiles on this Mac. Saving doesn’t run checks, enable projects or change publishing permissions. You can preview a project at any time.

Only **Enable Automation** registers the background job with macOS. The first check runs at the next due time. After wake or login, the job checks only the latest missed interval. It runs projects one at a time. Quitting Upkeep or switching profiles doesn’t stop the job.

- **Reports only** saves results. It never pushes changes.
- **Review before publishing** asks for your approval on this Mac before each eligible push.
- **Automatic** can push to `main` after the checks pass and independent review approves the change. Upkeep still asks about changes that need your judgement.

A push can trigger deployment or database migrations. Upkeep never creates pull requests or remote review branches. It can check groups of dependencies separately so a failed update doesn’t stop unrelated work.

### Read reports and review proposals

Upkeep asks macOS to notify you only about problems and reviews. Open the dashboard or **History** (⌘Y) to read the report and its next step. You can still read previous results while Upkeep refreshes. If the refresh fails, click **Try Again** in History or Automation. History shows pending reviews, unresolved blocks and up to 50 recent results. Click **Show Reports in Finder** to find older files.

- **Skip** closes the proposal without a push. If Upkeep can verify the pending review but not its report or diff, you can skip it but can’t approve it.
- **View Changes** shows the exact diff. Click **Approve & Push…** to check the target and change ID. Confirm with **Approve & Push**.
- Upkeep checks the proposal against current `main` before it pushes. You can’t override failed checks, security blocks, changed proposals or missing independent approval.

Press ⌘[ to go back or ⌘1 to return to the dashboard while the panel is open.

### Stop automation

In **Automation**, click **Disable…** next to the repository to stop its checks and revoke pending approvals. Reports remain available. Disable the project before changing its repository, project type or policy, or removing it. To resume, run a new trial.

If Upkeep can’t read the service status or disable a project, schedules may still be active.

1. Open **Automation** in the original profile. If **Stop Locally…** is available, check the repository and confirm the stop request.
2. Check that Upkeep saved the request. The service honours it even if you restore Node later. A push already underway may finish.
3. If you can’t save the request, check access to the private service folder. Refresh with ⌘R and try again.

If a push may have started, check GitHub and the deployment before you try again.
