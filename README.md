# Upkeep

Upkeep is a Mac menu bar app for previewing dependency updates. Choose a GitHub repository, edit the prompt and start a preview. Pi works on a disposable copy of `main`. You get a summary and a diff. Upkeep doesn’t schedule runs, publish changes or edit your local project.

**Use only repositories you trust.** Apple Container runs project code in a temporary Linux VM with network access, including access to services on your network. Pi can send your prompt, source files and command output to the model. Keep secrets out of the repository, prompts and notes.

## Run a preview

1. Open Upkeep from the menu bar. Upkeep creates your profile on first launch.
2. Choose **Add Project…** (+) in the header and enter a name. Enter a repository name or choose **Browse…**. Select **React app** or **React Native (Expo)**. You don’t need a local folder for previews.
3. Select the project and choose **Preview Updates…**. Check the GitHub account, repository, Pi provider, model, requested thinking level and prompt. If there’s no available default, choose **Choose Model…**.
4. Choose **Start Preview**. In the report header, choose **Open in Editor** to open `report.md` and, if available, `change.diff`. **History** (⌘Y) shows recent reports.

If the latest preview proposed changes, choose **Changes to review** on the dashboard to reopen the report.

Use **Actions** (…) to show the report in Finder, copy the report or copy the diff. Check for sensitive information before sharing.

Upkeep opens reports and diffs in the editor you choose in **Settings**, or the macOS default for each file type if you haven’t chosen one.

**Browse…** lists eligible repositories for your active GitHub account. If you own more than 2,000 repositories, enter the name without the owner or `.git` suffix.

Use **Choose Folder…** to link a local project. Upkeep can detect the project type from `package.json`. Choose a folder for **Local only** or if you omit the repository. You can add a PNG or JPEG logo.

Upkeep follows Pi’s saved provider, model and thinking level. In **Settings → Pi Model**, select a model or thinking level to override Pi’s defaults. **Follow Pi** clears both overrides. Upkeep won’t substitute a different model if your choice becomes unavailable. The thinking menu shows only levels the model supports. If a saved level is unavailable, Upkeep uses the next higher level or the highest one available.

The project type selects the default instructions. Change them in **Settings → Maintenance Prompts**. Choose **Edit Project…** in the project header to add project-specific notes. Changes on the preview screen apply only to that run.

Pi chooses the package commands, fixes and checks. **Changes proposed** and **No changes made** describe the diff, not whether checks passed. Review Pi’s summary and the changes yourself. Upkeep saves the report and diff under `reports/` in the profile folder and discards the workspace. **Open Local Folder in Editor** opens your own files, not the preview.

Each new report includes the Pi provider, model and total preview time. It shows the thinking level Pi reported, or the requested level if Pi didn’t return one. If the preview fails, Upkeep saves an error report with the requested settings and duration, without a partial diff.

## Profile and reports

Upkeep uses one profile at `~/Library/Application Support/Upkeep/Profile/`. In the **Settings** header, choose **Open Profile Folder** to see `Upkeep.json` and `reports/` in Finder. In the **History** header, choose **Open Reports Folder** to go straight to the reports.

Upkeep leaves profiles from earlier versions in place. To use one of them:

1. Quit Upkeep. In Finder, choose **Go → Go to Folder** and enter `~/Library/Application Support/Upkeep/`. If needed, create `Upkeep` in `Application Support`.
2. If `Profile` already exists, move it somewhere safe first. Don’t merge the folders.
3. Copy the entire old profile folder into `Upkeep` and name the copy `Profile`. Check that `Upkeep.json` and `reports/` are directly inside `Profile`.
4. Open Upkeep and check your projects and history. Upkeep asks before it uses a saved editor that you haven’t approved on this Mac.

## Requirements

- A Mac with Apple silicon and macOS 27 or later.
- A stable Node 26.x release from Homebrew, the Node installer or nvm.
- GitHub CLI signed in to `github.com`. Choose an active, non-fork repository that your personal account owns. Its default branch must be `main`.
- A stable Pi CLI 1.x release (1.11.0 or later), installed globally with npm. Pi can be installed under another nvm version. Use `/login` in Pi to sign in to a built-in provider or save a literal API key. To save a Pi default, select the model in `/model` and press Ctrl+S.
- [Apple Container](https://github.com/apple/container/releases) installed at `/usr/local/bin/container`. Upkeep was tested with version 1.8.

Upkeep trusts these tools in their standard locations. It doesn’t search your shell’s `PATH` or the project folder. It lists chat models from Pi’s bundled offline catalog. Upkeep skips a provider if `~/.pi/agent/models.json` sets a custom endpoint for the provider or any of its chat models. If the file exists, use plain JSON without comments. Upkeep can’t list models or start a Pi run if it can’t check the endpoints. Provider extensions, environment credentials and key commands aren’t supported.

Choose **Settings → Check Setup** to check Node, your GitHub sign-in, Apple Container, the local Node image, Pi and your selected model. Only the GitHub check goes online. It reads the current account with `gh api user`. Upkeep checks the model in Pi’s offline catalog, not with the provider. It doesn’t install tools, start containers or refresh Pi credentials. After you fix a problem, choose **Check Again** in the header.

Before the first preview, start Apple Container and download the Node image:

```sh
container system start
container image pull node:26-bookworm
container run --rm --init node:26-bookworm node --version
```

The first run can download Apple’s init image. Keep the service running for previews. Upkeep checks for the local `node:26-bookworm` tag before it starts a container.

If you installed an earlier build with automation enabled, disable it there before replacing the app. This build does not manage old background jobs. Check any custom prompts that were written for review only.

## Build and test

Use Xcode 27.3 and Node 26.15.1. Install Corepack separately because Node 26 doesn’t include it. From the repository root, install the development dependencies once:

```sh
(cd Engine && corepack yarn install --immutable)
```

Open `App/Upkeep.xcodeproj`, select **Upkeep → My Mac** and press ⌘R. Xcode resolves the Swift Subprocess package, builds the [TypeScript engine](Engine/README.md) and signs the app locally. Press ⌘U for Swift tests.

```sh
(cd Engine && corepack yarn lint && corepack yarn format:check && corepack yarn test)
(cd App && xcrun swift-format lint --strict --recursive Upkeep UpkeepTests)
xcodebuild -project App/Upkeep.xcodeproj -scheme Upkeep -destination 'platform=macOS' \
  -configuration Debug -derivedDataPath App/DerivedData test
xcodebuild -project App/Upkeep.xcodeproj -scheme Upkeep -destination 'platform=macOS' \
  -configuration Release -derivedDataPath App/DerivedData build
```

To install, quit Upkeep and copy `App/DerivedData/Build/Products/Release/Upkeep.app` to `~/Applications/`. Open the copy in Applications. No developer team is required.
