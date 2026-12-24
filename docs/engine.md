# How runs work

1. The [Mac app](../README.md) sends the confirmed account, project, repository, project type, [run mode](projects.md#run-modes), prompt and model settings to the engine.
2. The engine checks the saved project and GitHub account. GitHub CLI downloads an archive of the current `main` commit using GET requests.
3. Apple Container starts a disposable Linux VM. The engine extracts the archive from standard input and commits the initial files to a temporary `main` branch. The workspace has no Git remote, host mounts or host credentials.
4. Pi runs on the Mac. Its only tool, `workspace`, passes Bash commands over standard input to `/tmp/work` in the container. The host shell doesn’t interpret the commands.
5. The engine compares the final files with the initial commit, even if Pi made commits. Git uses the project’s ignore rules plus `node_modules/`. The engine discards the workspace. If Pi fails, it saves only an error report.
6. If there’s a diff, Upkeep starts a fresh container from the same archive without Pi. It detects [checks](projects.md#automatic-checks) in the original root `package.json`, independently of Pi. Without that file or matching scripts, Upkeep skips the install and records **Not validated**.
7. When Upkeep finds checks, it requires one supported root lockfile. It applies the patch and verifies the exact diff. Validation fails if the proposal switches lockfiles or changes or removes a detected script. Upkeep doesn’t select scripts added by the patch.
8. Upkeep runs `npm ci`, Yarn 4 `install --immutable` or pnpm `install --frozen-lockfile`, then each detected script. A nonzero script exit fails validation, but Upkeep continues with the remaining checks. A failed install, tracked edit, timeout or container error stops the run. Before each command, Upkeep also rejects `.npmrc` files or links in the project root or container user’s home folder.
9. Upkeep keeps the [report and diff](projects.md#review-a-run) even if validation fails. `report.json` records the base commit, install and check results. For a pass, it also records the SHA-256 digest of the patch. `report.md` shows the results separately from Pi’s summary.

Both modes use the same workspace and validation steps. Upkeep records the mode in `report.json` and `report.md`, including error reports. Projects and reports without a `runMode` use **Manual review**. Upkeep doesn’t rewrite them when it reads them.

## Isolation and limits

Only run checks on trusted repositories. The container can reach the internet and services on your network. Upkeep excludes common secret files such as `.env`, `.npmrc` and private keys, but it can’t identify every secret. Pi can send prompts, source and command output to the model.

The engine requires a local `node:26-bookworm` image. It tries to install Corepack 0.37.0 under `/home/node/.local` for Yarn and pnpm. If the registry is unavailable, npm remains available. Commands run as `node` without Linux capabilities or privilege escalation.

Each command has five minutes. Pi receives the last 16,000 characters of combined output. A Pi run has twenty minutes. Each container has a 30-minute limit, including setup. The archive limit is 100 MiB and the diff limit is 4 MiB.

## Pi and credentials

Upkeep supports built-in providers with stored OAuth credentials or literal API keys. It doesn’t use provider extensions, environment credentials or key commands. It skips providers with a custom `baseUrl` on the provider, a model or a model override. If `~/.pi/agent/models.json` exists, it must contain plain JSON. Discovery and runs stop if Upkeep can’t check the endpoints.

Upkeep reads `defaultProvider`, `defaultModel` and `defaultThinkingLevel` from Pi’s settings. For discovery it starts Pi offline with `--mode rpc --no-tools` in a private directory. It uses placeholder credentials and sends one `get_available_models` request. Pi doesn’t load the user’s settings or `models.json` in that directory.

Before a run, Upkeep checks the endpoints again and runs `pi auth check`. Pi can refresh OAuth credentials. Upkeep checks the Codex account ID for Codex OAuth. Only the selected provider’s credential goes to the `--mode json` run, without a refresh token. Upkeep removes the temporary credentials on success or failure.

Upkeep disables Pi’s built-in tools, project context, unrelated extensions, MCP and session storage. It enables only the signed workspace tool. The engine checks the provider and model before the run and again in assistant messages. It reads the thinking level from the final assistant `message_end` when available.

## App requests

The app starts a separate engine process for each JSON request over standard input and output. Up to two projects can run in parallel, each with its own temporary files and containers. See the [request schema](../Engine/src/types/preview.ts) and [Swift client](../App/Upkeep/Maintenance/MaintenanceClient.swift).

| Action | Purpose |
| --- | --- |
| `githubOwner` | Get the active GitHub login. |
| `repositories` | Return the owner and eligible names. Check the account ID and login before and after browsing. Reject more than 2,000 results before filtering. |
| `piModels` | Return supported chat models, thinking levels and available defaults. Non-reasoning models offer `off`. Only models that explicitly support `xhigh` or `max` offer those levels. |
| `checkSetup` | Check local tools, the image and the model catalogue. Only `GET /user` goes online. See [Check setup](setup.md#check-setup). |
| `preview` | Check the repository and `preset` against the saved project. Confirm the GitHub account. Run the confirmed prompt with `react`, `expo`, `node` or `monorepo`. Require `runMode` (`reportOnly` or `manualReview`) without changing the saved default. |
| `status` | List the latest 50 readable summaries, optionally filtered by project ID before the limit. Combined history also includes each linked project’s latest report-only result. Both include current manual proposals and any newer manual failure for each proposal. Include dismissed proposals so you can restore them. Report-only and archived runs never replace proposals. A valid `preview` report takes priority over an archive with the same ID. |
| `details` | Load the report and any diff on demand. Reject a missing diff or a diff that doesn’t match the digest of the passing patch. |

## Engine development

Use `#src/` imports across folders and `.ts` extensions for relative imports. The build produces `dist/index.mjs` and `dist/workspace.mjs`. Xcode bundles both files in the signed app. See [Build and test](setup.md#build-and-test).
