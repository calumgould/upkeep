# Preview engine

Use the [Mac app](../README.md) to start a preview. The engine handles one request at a time through standard input and output. The app supplies the [profile folder](../README.md#profile-and-reports) for previews and report requests.

For browsing, send `{"action":"repositories"}`. The engine checks the GitHub account ID and login before and after browsing. It returns `{owner, repositories}` for active, non-fork repositories the user owns with `main` as the default branch. If GitHub returns more than 2,000 repositories before filtering, the engine returns an error rather than a partial list.

For model selection, send `{"action":"piModels"}`. The engine returns `models` as `{provider, model, thinkingLevels}` entries and `defaultThinkingLevel` (normally `medium`). It includes a `defaultModel` pair only if Pi’s saved provider and model match an available pair. The app applies profile overrides and confirms the exact `provider`, `model` and `thinking` values before sending a preview.

**Check Setup** sends `{"action":"checkSetup"}` only on request. The engine returns the Node version (`node`) and separate results for `github`, `container` and `image`. It checks the installed Pi package version (`piVersion`) and returns the same `catalog` as `piModels` or a `piError`. The app checks the selected model or Pi default against that catalog. If Node 26 is missing, the app shows the Node installation instructions.

The only network request for setup is `GET /user` via GitHub CLI. Upkeep reads `container system status --format json` and runs `container image inspect node:26-bookworm`. It doesn’t pull images, start containers, write to the profile, refresh Pi credentials or send a prompt.

For a preview:

1. The engine checks the confirmed owner and repository. GitHub CLI downloads an archive of the current `main` commit with a GET request.
2. Apple Container starts a Linux VM. Upkeep tries to install Corepack 0.37.0 under `/home/node/.local` for Yarn and pnpm. If the registry is unavailable, npm still works. Upkeep extracts the archive from standard input and commits the initial files to a disposable `main` branch. The container has no remote, host mounts or host credentials.
3. The installed Pi CLI gets the confirmed prompt and one tool, `workspace`. It can run Bash commands in `/tmp/work` in the container. The tool passes command text over standard input, never to a host shell.
4. Upkeep compares the final files with the initial commit, even if Pi made commits. Git uses the project’s ignore rules plus `node_modules/`. Upkeep removes the workspace and saves Pi’s summary and the diff in the profile. If Pi fails, Upkeep saves only the error report.

`report.md` includes the provider, model and elapsed preview time. Upkeep uses `thinkingLevel` from Pi’s final assistant `message_end`. If Pi omits it or the preview fails, the report labels the requested level. The app copies the report text or the complete `change.diff` without changing the files.

## Boundaries

The container has network access. Use trusted repositories only. Upkeep excludes common secret files such as `.env`, `.npmrc` and private keys, but cannot identify every secret. Source and command output can reach the model.

Pi runs on the Mac with its built-in tools, project context, unrelated extensions, MCP and session storage disabled. Only Upkeep’s signed workspace tool is enabled. Upkeep reads `defaultProvider`, `defaultModel` and `defaultThinkingLevel` from `~/.pi/agent/settings.json`. Only built-in chat providers with stored OAuth credentials or literal keys qualify. Upkeep skips key commands and environment overrides.

For discovery, Upkeep starts Pi offline with `--mode rpc --no-tools` in a temporary private directory without user settings or `models.json`. It substitutes placeholders for credentials, sends one `get_available_models` command and closes standard input. Only validated chat IDs, providers and supported thinking levels reach the app. Non-reasoning models offer only `off`. A `null` mapping removes a level. `xhigh` and `max` require explicit string mappings.

Upkeep reads `~/.pi/agent/models.json` as plain JSON without running commands or passing the file to Pi. A `baseUrl` on a provider, a chat entry in `models` or an entry in `modelOverrides` excludes the whole provider. Upkeep checks again before authentication and before it sends the prompt. If the file exists but Upkeep can’t check the endpoints, discovery and previews stop with an error.

Before sending the prompt, Upkeep runs `pi auth check` and lets Pi refresh OAuth credentials. Upkeep checks the Codex account ID for Codex OAuth. The `--mode json` run gets only the selected provider’s credential, without the refresh token. Upkeep checks the exact model and thinking level against the private catalog before the run. It checks the provider and model again in the assistant messages. It removes the temporary credentials on success or failure.

Follow the [Apple Container setup](../README.md#requirements) on a Mac with Apple silicon. The engine uses `/usr/local/bin/container` and checks for the local `node:26-bookworm` image before each run. Apple Container may download its init image on first use.

Workspace commands run as `node` with no Linux capabilities or privilege escalation. Each command has five minutes. Pi receives the last 16,000 characters of combined command output. The Pi run has twenty minutes. Source archives are limited to 100 MiB and diffs to 4 MiB.

The app shows the latest 50 readable summaries. Reports from older builds are marked **Archived** and don’t affect the dashboard. If two reports share an ID, a valid preview summary takes priority. The engine reads the report text and diff only when you open a report. If an expected diff is missing, the app reports that the changes are unavailable.

## Development

Use Node 26.15.1 and install Corepack separately. Run these commands in `Engine/`. Node runs the TypeScript tests directly. They use fixtures and don’t require a live account.

```sh
corepack yarn install --immutable
corepack yarn typecheck
corepack yarn lint
corepack yarn format:check
corepack yarn test
corepack yarn build
```

The build produces `dist/index.mjs` and `dist/workspace.mjs`. Xcode includes both in the signed app. Keep shared types in `src/types`, helpers in `src/utils` and tests in `__tests__`. Use package imports such as `#src/utils/tools` across folders. Include the `.ts` extension for relative imports such as `./preview.ts`.
