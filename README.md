# Upkeep

A Mac menu bar app for previewing dependency updates. Pi works on a disposable copy of `main`. Upkeep runs [automatic checks](docs/projects.md#automatic-checks) on proposed changes and saves a report and diff. Upkeep doesn’t change your checkout or publish anything.

## Setup

Use an Apple silicon Mac with macOS 27 or later, Node.js 26, GitHub CLI, Pi CLI 1.11 or later in the 1.x series, and Apple Container. Sign in to GitHub and Pi.

Start Apple Container and download the image:

```sh
container system start
container image pull node:26-bookworm
```

Open Upkeep and choose **Settings → Check Setup**. To build the app yourself, see [Build and test](docs/setup.md#build-and-test).

## First run

**Only run checks on repositories you trust.** Project code has network access. Pi can send code, prompts and command output to the model.

Choose **Add Project…** (+). Link a local folder if you have one, select a GitHub repository and check the name and type. New projects use **Report only**. Choose **Manual review** if you want proposed changes on the dashboard.

Open the project and choose **New Run…**. Check the [run mode](docs/projects.md#run-modes) and prompt, then select **Start Run**.

## Guides

- [Setup, builds and troubleshooting](docs/setup.md)
- [Projects, prompts and reports](docs/projects.md)
- [How runs work](docs/engine.md)
