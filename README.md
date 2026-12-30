# Upkeep

A Mac menu bar app for reviewing dependency updates. Pi works on a disposable copy of `main`. Upkeep checks the patch independently and saves a report and diff. You can [apply changes locally](docs/projects.md#apply-changes) or have Upkeep open and optionally merge a pull request.

## Setup

Use an Apple silicon Mac with macOS 27 or later, Node.js 26, GitHub CLI, Pi CLI 1.11 or later in the 1.x series, and Apple Container. Sign in to GitHub and Pi.

From the repository root, start Apple Container and build the Node.js and PostgreSQL image:

```sh
container system start
container build --tag upkeep:node26-pg15 --file Engine/container/Containerfile Engine/container
```

Open Upkeep and choose **Settings → Check Setup**. To build the app yourself, see [Build and test](docs/setup.md#build-and-test).

## First run

**Only run checks on repositories you trust.** Project code has network access. Pi can send code, prompts and command output to the model.

Choose **Add Project…** (+). Link a local folder if you have one, select a GitHub repository and check the name and type. New projects inherit **Settings → Default Run Mode**. Choose **Manual review** to decide what to apply or select a publishing mode to automate updates.

Open the project and choose **New Run…**. Check the [run mode](docs/projects.md#run-modes) and prompt, then select **Start Run**.

Set a [default schedule](docs/projects.md#schedules-and-notifications) in **Settings** or choose **Schedule…** on a project. Settings also lets you enable completion notifications and open Upkeep at login.

## Guides

- [Setup, builds and troubleshooting](docs/setup.md)
- [Projects, prompts and reports](docs/projects.md)
- [How runs work](docs/engine.md)
