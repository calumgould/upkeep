# Projects, prompts and reports

## Add a project

Choose **Add Project…** (+).

1. If you have a local checkout, click **Choose Folder…**. Upkeep suggests a name and project type. A folder is required for **Local only** projects.
2. For maintenance runs, choose **Browse…** or enter the GitHub repository name without the owner or `.git` suffix.
3. Check the name, project type and [run mode](#run-modes). Add a logo or project notes if needed, then choose **Add Project**.

Upkeep supports active, non-fork repositories that your personal GitHub account owns and that use `main` as the default branch. If you own more than 2,000 repositories, enter the name directly.

Runs use GitHub, not your checkout. Click the local path on the project screen to open it in Finder. The editor shortcut opens your checkout.

When you add a local folder to a new project, Upkeep looks for an app icon before it tries a logo. It checks common locations such as `assets/icon.png` and `apps/web/public/icon.svg`. If you choose or remove a logo, Upkeep keeps your choice even if you change folders.

**Choose Logo…** accepts PNG, JPEG and static SVG files up to 4 MB and 4,096 pixels per side. Upkeep saves a PNG thumbnail up to 128 pixels per side in your profile. An SVG with light and dark colours keeps one version.

## Project types

The project type selects the default maintenance prompt. Choose a type yourself or use **Detect** with a linked folder.

| Type | When Upkeep suggests it |
| --- | --- |
| Monorepo | The root `package.json` declares workspaces, or Upkeep finds at least two packages. The root manifest is optional. |
| React Native (Expo) | The root package includes React, React Native and Expo. |
| React app | The root package includes React without React Native or Expo. |
| Node.js / TypeScript | The root package declares `engines.node`, `typescript` or `@types/node` and has no React, React Native or Expo dependencies. |
| Local only | Upkeep can’t identify a supported type. You can still open the folder in your editor. |

Detection checks for monorepos first. A nested `package.json` counts only if it declares a name, scripts, dependencies or an entry point. A file that only sets the module type doesn’t count.

Upkeep skips links, hidden folders and common dependency and build folders. It checks up to 10,000 entries, eight levels deep, and reads up to 32 nested `package.json` files. Choose a type manually if the suggestion doesn’t fit.

## Run modes

Choose **Settings → Default Run Mode** for manual and scheduled runs. New profiles start with **Report only**. Changing the default doesn’t change any schedules or grant publishing permission.

To override the default, add or edit a project and select **Run mode** below **Project type**. Choose **App default** to follow the default again. This choice is independent of **Use App Default** for schedules. Local-only projects have no run mode.

- **Report only** saves the result in **History** and shows it under **Recent reports**. It leaves pending reviews alone, even if Pi finds no changes.
- **Manual review** queues proposed changes under **Changes to review**. You can apply a validated patch locally or open a pull request.
- **Open Pull Request** opens a ready-for-review PR against `main` and leaves it open.
- **Open and merge PR** opens a PR and waits up to 15 minutes for GitHub checks and required reviews. If GitHub clears the PR, Upkeep squash merges it. Otherwise, it leaves the PR open and links to it from the report.

Both PR modes can publish any supported patch that passes validation, including source repairs. GitHub workflows can run as a result. These modes don’t change your local checkout. Closing the panel doesn’t stop the run.

Before the first run in each publishing mode, check the account, repository and action. Choose **Allow and Start Run** to approve that combination on this Mac. Permission to open PRs doesn’t allow merges. Copying a profile doesn’t transfer approval. Select **Report only** or **Manual review** to prevent automatic publishing.

## Prompts and models

The built-in prompts ask Pi to check every direct dependency against its registry, including major releases outside the declared range. Pi should test compatible upgrades, respect patches, exclusions and release safeguards, and explain deferred upgrades by shared constraint. Custom prompts replace these instructions.

- **Settings → Maintenance Prompts** changes or resets the instructions for a project type. The monorepo prompt covers the root, nested packages and API tests. The Expo and monorepo prompts keep the current Expo SDK. The default prompts allow test migrations only on temporary databases created inside the container. They prohibit existing databases and live application services. These instructions don’t block network access. Upkeep preserves your custom prompts and notes.
- **Edit Project… → Project notes** adds instructions for one repository. List the checks to run, packages to keep compatible and any services to avoid. Don’t include secrets.
- **New Run…** starts with the project’s default mode and combined prompt. You can change both for this run only. Check the GitHub account, repository, model and thinking level before you choose **Start Run**.

Upkeep follows Pi’s defaults unless you override them in **Settings → Pi Model**. **Follow Pi** clears both overrides. Upkeep won’t substitute another model. If a thinking level is unavailable, it uses the next higher level or the highest available level.

## Background runs

**Start Run** returns you to the dashboard. You can close the panel, browse reports or start a second project. A spinner marks each running project. You can run up to two different projects at once.

During automatic publishing, the project shows **Publishing…** and then **Waiting for GitHub…** while the PR awaits checks or reviews. Open the report for the PR link. Only interrupted writes with an unconfirmed result show **Check outcome**.

When a run finishes, Upkeep updates the dashboard and History without changing your screen. Wait for a project to finish before editing it or starting it again. You can quit Upkeep when both runs have finished.

## Schedules and notifications

Choose **Settings → Default Schedule** to set the schedule for existing and new linked projects on this Mac. The default starts on **Manual**. Select **Daily**, **Weekly** or **Monthly**, choose the local time and day, then select **Save Schedule**. In shorter months, Upkeep uses the last day if needed.

To make an exception, open the project, choose **Schedule…** and turn off **Use App Default**. Choose **Manual** to opt out or set a custom schedule. Changes to the app default won’t affect either choice. Turn **Use App Default** back on and save to follow the default again.

The project screen shows the next run or a missing approval. Scheduled runs use the project’s mode if set, otherwise the app default. They use the saved prompt, notes and Pi settings. One-off overrides don’t change the schedule. For either PR mode, approve the account, repository and action through **New Run…** first. Changing the linked repository clears a custom schedule. Projects using the default follow it after GitHub verifies the new repository.

Upkeep checks for due projects every minute, on launch and when the Mac wakes. It runs a missed schedule once, even after several missed intervals. If two projects are busy, other projects wait. Upkeep can’t run while closed or asleep. Enable **Open Upkeep at login** in Settings to resume after signing in.

If the GitHub or Apple Container setup check fails, Upkeep retries twice at 15-minute intervals. It never retries failed tests or writes. Scheduled PR runs skip repositories with open Upkeep PRs or unconfirmed actions. Check the report and GitHub before dismissing an unresolved review.

In **Settings**, enable **Notify when a run finishes** and allow macOS notifications. Each manual or scheduled result shows the project name and outcome, without logs or prompts. Upkeep doesn’t notify for individual setup retries. Schedules and notification settings stay on this Mac.

## Automatic checks

Pi inspects the project and decides which checks to run. Use project notes to ask Pi for extra checks. Notes don’t change Upkeep’s independent validation.

If Pi proposes changes, Upkeep reads the original root `package.json` in a fresh container. It looks for non-empty scripts named `typecheck`, `lint`, `format:check`, `test`, `build` and `check`. Upkeep applies the patch, performs a locked install and runs every matching script in that order.

If there’s no root `package.json` or no matching script, Upkeep skips the install and checks. Review the diff manually.

## Review a run

**Recent reports** shows the latest **Report only** result per linked project. Click a row to open the report. Click **×** to hide it until that project finishes another report-only run. The report stays in History.

**Changes to review** lists the latest outstanding proposal for each linked project, newest first. A new proposal replaces the previous one. If Upkeep completes the selected action or finds no changes, the queue clears for that project. A failed run leaves the previous proposal in place.

Open the project or **History** for links to the PR or commit. If validation or publishing fails, see **Changes to review**. Upkeep won’t switch to another publishing method. If `main` or the PR changed, inspect GitHub before starting another run.

Use the clock on a project to see its latest 50 runs. The dashboard clock or **⌘Y** opens History for all projects. Both include older current reviews. **Diff saved** and **Changes proposed** both mean the run produced a diff. **No changes made** means it didn’t. These results are separate from Pi’s summary.

- **Validation passed** means the locked install and all checks in the report passed on that patch. When you open the report, Upkeep checks that the saved diff still matches the patch. If the diff changed, start a new run.
- **Validation failed** keeps the proposal and diff for review. Check the report for failed or skipped steps. When available, the report includes an excerpt from each failed command. Upkeep filters common credentials, but check for sensitive data before sharing.
- **Not validated** means Upkeep found no matching scripts or the report has no validation result.

Click **×** beside a proposal or **Dismiss Review** in the report to hide it. To undo this, open the current proposal in **History** and choose **Restore Review**. Upkeep saves this choice in `Upkeep.json` for that report only. It doesn’t change the report or apply the diff.

**Open in Editor** opens `report.md` and, when present, `change.diff` in the editor you chose in **Settings**. Otherwise, macOS uses the default app for each file type. **Actions** (…) lets you show the report in Finder, copy the report or copy the diff. Check for sensitive information before sharing.

Reports include the run mode, provider, model, thinking level and duration. If Pi doesn’t report a thinking level, Upkeep labels the requested level. If Pi fails, Upkeep saves an error report without a partial diff.

## Apply changes

Open the current proposal and inspect the diff in your editor. Wait for active runs to finish. Only proposals marked **Validation passed** can proceed. For **Manual review**, choose **Apply Changes…** and select an action. For earlier PR proposals awaiting confirmation, use **Open Pull Request…** in the report.

- **Apply Locally…** requires a linked, clean checkout on `main` at the reviewed commit. Its `origin` must match the GitHub repository. Finish any Git operation and move or commit untracked files first. Upkeep leaves the changes unstaged and uncommitted.
- **Open Pull Request…** doesn’t need a checkout. Check the title, new branch and changed files. Confirming creates a ready-for-review pull request against `main`. Upkeep never merges it. The branch and pull request can trigger GitHub workflows.

Upkeep checks the GitHub account and `main`, then validates the saved patch again without Pi. Check the destination and files before confirming. If `main` moved, start a new run.

After success, the proposal leaves the queue. Open **History** for the outcome and pull request link. If the outcome is unclear, check `git status` or look for the named branch and pull request on GitHub. Upkeep won’t repeat the write or remove the branch. Resolve any partial changes before starting another run.

## Profile and reports

Upkeep creates `~/Library/Application Support/Upkeep/Profile/` on first launch. Choose **Open Profile Folder** in Settings for `Upkeep.json` or **Open Reports Folder** in History for `reports/`.

To use a profile from an earlier build:

1. Quit Upkeep and open `~/Library/Application Support/` in Finder. Create `Upkeep` if needed.
2. Move any existing `Upkeep/Profile` folder somewhere safe. Don’t merge profiles.
3. Copy the old profile into `Upkeep` and name it `Profile`. Check that it contains `Upkeep.json` and `reports/` directly.
4. Open Upkeep and check your projects, prompts and history. Upkeep asks before it uses a saved editor you haven’t approved on this Mac.
