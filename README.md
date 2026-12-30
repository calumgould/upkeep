# Upkeep

A Mac menu bar app for reviewing dependency updates. Pi works on a disposable copy of `main`. Upkeep checks the patch independently and saves a report and diff. You can [apply changes locally](docs/projects.md#apply-changes) or have Upkeep open and optionally merge a pull request.

## Setup

Use an Apple silicon Mac with macOS 27 or later. Download the `.dmg` from [GitHub Releases](https://github.com/calumgould/upkeep/releases/latest) when available, or [build from source](docs/setup.md#build-and-test). Drag Upkeep to Applications and open it there. The app isn’t notarised. Read the [first-launch guidance](docs/setup.md#install-from-a-disk-image) if macOS blocks it.

Upkeep opens in the menu bar. Follow **Check Setup** to install Node.js 26, GitHub CLI, Pi CLI and Apple Container. Sign in to GitHub and Pi, then choose **Build Image…**. You don’t need to clone this repository to use a release.

## First run

**Only run checks on repositories you trust.** Project code has network access. Pi can send code, prompts and command output to the model.

Choose **Add Project…** (+). Link a local folder if you have one, select a GitHub repository and check the name and type. New projects inherit **Settings → Default Run Mode**. Choose **Manual review** to decide what to apply or select a publishing mode to automate updates.

Open the project and choose **New Run…**. Check the [run mode](docs/projects.md#run-modes) and prompt, then select **Start Run**.

Set a [default schedule](docs/projects.md#schedules-and-notifications) in **Settings** or choose **Schedule…** on a project. Settings also lets you enable completion notifications and open Upkeep at login.

## Guides

- [Setup, builds and troubleshooting](docs/setup.md)
- [Projects, prompts and reports](docs/projects.md)
- [How runs work](docs/engine.md)
- [Building and publishing releases](docs/releases.md)
