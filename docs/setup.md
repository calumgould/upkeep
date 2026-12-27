# Set up Upkeep

Use an Apple silicon Mac with macOS 27 or later. If an older build has automation enabled, disable it there before replacing the app. Upkeep doesn’t manage old background jobs.

## Tools

- Install a stable Node.js 26.x release with Homebrew, the Node installer or nvm.
- Sign in to `github.com` with GitHub CLI. Use the personal account that owns the repositories you want to preview. Report-only runs and manual previews only need read access. Publishing needs write access to **Contents**. PR modes also need write access to **Pull requests**. For automatic merges, enable squash merging and make sure GitHub CLI can read checks, commit statuses and reviews.
- Install the Pi CLI globally with npm. Use a stable 1.x release from 1.11.0 onwards. Sign in with `/login` or save a literal API key for a built-in provider. Choose a default model with `/model` and press Ctrl+S.
- Install Apple Container at `/usr/local/bin/container`. Upkeep was tested with version 1.8. Start the service and build the image as shown in the [setup steps](../README.md#setup). The build installs PostgreSQL 15 in the image, not on your Mac. Rebuild it when the [Containerfile](../Engine/container/Containerfile) changes.

Upkeep looks for tools in standard locations, not in the project folder or your shell’s `PATH`. Pi can use a different nvm installation from Upkeep.

## Check setup

Choose **Settings → Check Setup**. Upkeep checks Node, your GitHub account, Apple Container, the local image, Pi and your selected model. Only the GitHub account check goes online. The model check uses Pi’s local catalogue. It doesn’t verify provider credentials.

- **Container or image unavailable:** Keep the service running. Build `upkeep:node26-pg15` if it’s missing. To verify the server tools, run `container run --rm --init upkeep:node26-pg15 pg_ctl --version`. The first run can download Apple’s init image.
- **Model unavailable:** Choose another model in **Settings → Pi Model**. Check for [unsupported provider settings](engine.md#pi-and-credentials).
- **Repository missing:** Check the active GitHub account and [repository requirements](projects.md#add-a-project).

Choose **Check Again** after you fix the problem. The check doesn’t install tools, start containers, refresh Pi credentials or change your profile.

## Build and test

Use Xcode 27.3 and Node.js 26.15.1. Install Corepack separately. Run these commands from the repository root:

```sh
(cd Engine && corepack yarn install --immutable)
open App/Upkeep.xcodeproj
```

Select **Upkeep → My Mac** and press ⌘R. Xcode resolves Swift Subprocess, builds the [TypeScript engine](../Engine/README.md) and signs the app locally. No developer team is required. Press ⌘U to run the Swift tests.

To check both projects and build a release from the command line:

```sh
(cd Engine && corepack yarn typecheck && corepack yarn lint && corepack yarn format:check && corepack yarn test)
(cd App && xcrun swift-format lint --strict --recursive Upkeep UpkeepTests)
xcodebuild -project App/Upkeep.xcodeproj -scheme Upkeep -destination 'platform=macOS' \
  -configuration Debug -derivedDataPath App/DerivedData test
xcodebuild -project App/Upkeep.xcodeproj -scheme Upkeep -destination 'platform=macOS' \
  -configuration Release -derivedDataPath App/DerivedData build
```

Quit Upkeep. Copy `App/DerivedData/Build/Products/Release/Upkeep.app` to `~/Applications/` and open that copy.
