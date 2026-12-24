# How previews work

1. The [Mac app](../README.md) sends the confirmed account, project, repository, project type, prompt and model settings to the engine.
2. The engine checks the saved project and GitHub account. GitHub CLI downloads an archive of the current `main` commit using GET requests.
3. Apple Container starts a disposable Linux VM. The engine extracts the archive from standard input and commits the initial files to a temporary `main` branch. The workspace has no Git remote, host mounts or host credentials.
4. Pi runs on the Mac. Its only tool, `workspace`, passes Bash commands over standard input to `/tmp/work` in the container. The host shell doesn’t interpret the commands.
5. The engine compares the final files with the initial commit, even if Pi made commits. Git uses the project’s ignore rules plus `node_modules/`. The engine discards the workspace and saves the [report and diff](projects.md#review-a-preview). If Pi fails, it saves only an error report.

## Isolation and limits

Only preview trusted repositories. The container can reach the internet and services on your network. Upkeep excludes common secret files such as `.env`, `.npmrc` and private keys, but it can’t identify every secret. Pi can send prompts, source and command output to the model.

The engine requires a local `node:26-bookworm` image. It tries to install Corepack 0.37.0 under `/home/node/.local` for Yarn and pnpm. If the registry is unavailable, npm remains available. Commands run as `node` without Linux capabilities or privilege escalation.

Each command has five minutes. Pi receives the last 16,000 characters of combined output. A Pi run has twenty minutes. The archive limit is 100 MiB and the diff limit is 4 MiB.

## Pi and credentials

Upkeep supports built-in providers with stored OAuth credentials or literal API keys. It doesn’t use provider extensions, environment credentials or key commands. It skips providers with a custom `baseUrl` on the provider, a model or a model override. If `~/.pi/agent/models.json` exists, it must contain plain JSON. Discovery and previews stop if Upkeep can’t check the endpoints.

Upkeep reads `defaultProvider`, `defaultModel` and `defaultThinkingLevel` from Pi’s settings. For discovery it starts Pi offline with `--mode rpc --no-tools` in a private directory. It uses placeholder credentials and sends one `get_available_models` request. Pi doesn’t load the user’s settings or `models.json` in that directory.

Before a preview, Upkeep checks the endpoints again and runs `pi auth check`. Pi can refresh OAuth credentials. Upkeep checks the Codex account ID for Codex OAuth. Only the selected provider’s credential goes to the `--mode json` run, without a refresh token. Upkeep removes the temporary credentials on success or failure.

Upkeep disables Pi’s built-in tools, project context, unrelated extensions, MCP and session storage. It enables only the signed workspace tool. The engine checks the provider and model before the run and again in assistant messages. It reads the thinking level from the final assistant `message_end` when available.

## App requests

The engine handles one JSON request at a time over standard input and output. See the [request schema](../Engine/src/types/preview.ts) and [Swift client](../App/Upkeep/Maintenance/MaintenanceClient.swift).

| Action | Purpose |
| --- | --- |
| `githubOwner` | Get the active GitHub login. |
| `repositories` | Return the owner and eligible names. Check the account ID and login before and after browsing. Reject more than 2,000 results before filtering. |
| `piModels` | Return supported chat models, thinking levels and available defaults. Non-reasoning models offer `off`. Only models that explicitly support `xhigh` or `max` offer those levels. |
| `checkSetup` | Check local tools, the image and the model catalogue. Only `GET /user` goes online. See [Check setup](setup.md#check-setup). |
| `preview` | Check that the repository and `preset` match the saved project. Run the confirmed prompt with `react`, `expo`, `node` or `monorepo`. |
| `status` | List the latest 50 readable summaries, plus each linked project’s current proposal and its latest failure if newer. Include dismissed proposals so you can restore them. Archived reports don’t affect the dashboard. A valid preview takes priority over an archive with the same ID. |
| `details` | Load the report and any diff on demand. Report an error if an expected diff is missing. |

## Engine development

Use `#src/` imports across folders and `.ts` extensions for relative imports. The build produces `dist/index.mjs` and `dist/workspace.mjs`. Xcode bundles both files in the signed app. See [Build and test](setup.md#build-and-test).
