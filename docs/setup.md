# Set up Upkeep

Use an Apple silicon Mac with macOS 27 or later. If an older build has automation enabled, disable it there before replacing the app. Upkeep doesn’t manage old background jobs.

## Install from a disk image

1. Download `Upkeep-<version>-arm64.dmg` and `SHA256SUMS` from the [same GitHub release](https://github.com/calumgould/upkeep/releases). In Terminal, compare `shasum -a 256` for the DMG with the corresponding line in `SHA256SUMS`.
2. Open the DMG, drag Upkeep to Applications and eject the image. Launch the copy in Applications. Don’t run it from the disk image.
3. Upkeep uses an ad hoc signature, not Apple Developer ID or notarisation. macOS may block the first launch. Only if you trust the source, follow [Apple’s Open Anyway instructions](https://support.apple.com/guide/mac-help/mh40617/mac). A matching checksum doesn’t verify the publisher.
4. Look for the Upkeep icon in the menu bar. On a new profile, Upkeep opens **Check Setup**. You can reopen it in Settings.

## Tools

- Install a stable Node.js 26.x release with Homebrew, the Node installer or nvm.
- Sign in to `github.com` with GitHub CLI. Use the personal account that owns the repositories you want to preview. Report-only runs and manual previews only need read access. Publishing needs write access to **Contents**. PR modes also need write access to **Pull requests**. For automatic merges, enable squash merging and make sure GitHub CLI can read checks, commit statuses and reviews.
- Install the Pi CLI globally with npm. Use a stable 1.x release from 1.11.0 onwards. Sign in with `/login` or save a literal API key for a built-in provider. Choose a default model with `/model` and press Ctrl+S.
- Install [Apple Container](https://github.com/apple/container/releases/latest) at `/usr/local/bin/container`. Upkeep was tested with version 1.8. Run `container system start` in Terminal.

Upkeep looks for tools in standard locations, not in the project folder or your shell’s `PATH`. Pi can use a different nvm installation from Upkeep.

## Check setup

Choose **Settings → Check Setup**. Upkeep checks Node, your GitHub account, Apple Container, the local image, Pi and your selected model. Only the GitHub account check goes online. The model check uses Pi’s local catalogue. It doesn’t verify provider credentials.

- **Container or image unavailable:** Start the service, choose **Check Again**, then **Build Image…**. After confirmation, Apple Container builds `upkeep:node26-pg15` from the bundled [Containerfile](../Engine/container/Containerfile). It downloads packages and may start the builder. PostgreSQL runs inside disposable containers, not on your Mac. To verify the tools, run `container run --rm --init upkeep:node26-pg15 pg_ctl --version`.
- **Model unavailable:** Choose another model in **Settings → Pi Model**. Check for [unsupported provider settings](engine.md#pi-and-credentials).
- **Repository missing:** Check the active GitHub account and [repository requirements](projects.md#add-a-project).

Choose **Check Again** after you fix a problem. Checking alone doesn’t install tools, build images or change your profile. If building from source, you can also rebuild the image from the repository root:

```sh
container build --tag upkeep:node26-pg15 --file Engine/container/Containerfile Engine/container
```

## App updates

In a published build, choose **Settings → Check for Updates…**. Enable **Check for updates automatically** to let Sparkle check in the background. Automatic checks start off. Upkeep verifies the feed and download signatures before installation. You choose when to install. Finish any maintenance runs first.

Local builds without a Sparkle public key don’t check for updates. Install a published DMG to switch to release updates. See [Releases](releases.md).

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
