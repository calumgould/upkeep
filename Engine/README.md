# Upkeep engine

Use the [signed Mac app](../README.md#build-and-test) for previews, trials and scheduled checks. The build does not install tools, sign in, download images or start a schedule.

## Development

[Install the engine dependencies](../README.md#build-and-test) before the first build. Xcode runs `corepack yarn build` for the app. To check the engine separately, run these commands from `Engine/`:

```sh
corepack yarn typecheck
corepack yarn lint
corepack yarn format:check
corepack yarn test
corepack yarn build
```

Yarn 4.19.0 uses `node_modules`. TypeScript 7 checks the source and tests. ESLint uses the TypeScript 6 API. Node runs the tests in `__tests__/` with temporary files and built-in macOS utilities. They need no accounts, Docker, network access or scheduled job.

The build checks types and bundles the engine and its dependencies into two JavaScript files in `dist/`:

- `src/index.ts` → `index.mjs` handles app requests and scheduled checks.
- `src/agents/codex.ts` → `codex.mjs` runs the independent review.

The app checks the signature and exact file list. A trial binds both files and the selected tools to the installation.

## Local tools

- Use stable Node 24.12 or later in the 24 series, or Node 26. It runs the bundles and provides SQLite. Install Apple’s command line tools for Git.
- Use GitHub CLI 2.40 or later in the 2 series. Sign in to `github.com` with macOS Keychain. Keep `~/.config/gh/hosts.yml` private. Upkeep expects one host, a `users` list and a matching active `user`. It rejects inline tokens and custom YAML layouts.
- Use a global npm installation of `@earendil-works/pi-coding-agent` 1.11.x with the same version of `@earendil-works/pi-ai`. Upkeep checks the CLI and SDK files because the review uses version-specific modules. Sign in to Pi with Codex OAuth. The review uses `openai-codex/gpt-6.3-astra` without tools or an API key fallback.
- Start Docker Desktop with Docker CLI 24 or later. Use the local `desktop-linux` context and `~/.docker/run/docker.sock`. Remove Docker proxy injection before a trial. The service never pulls an image.

Upkeep checks standard system locations and Homebrew under `/opt/homebrew` and `/usr/local`. It also checks `/Applications/Docker.app` and links from `~/.docker/bin`. Node and global Pi packages can use versioned installations under `~/.nvm/versions/node/`. The service ignores your shell’s `PATH`, project tools and profile settings when it selects executables.

Use tools that belong to you or root. Files and parent folders must not allow group or public writes. The admin group can write to Homebrew folders and the root-owned `/Applications` folder. Upkeep accepts standard links to approved locations such as the Homebrew Cellar. It rejects links into projects and temporary folders.

## Repository browser

**Browse…** reads the local GitHub CLI login and immediately loads repositories. The service uses the verified CLI to read `GET /user` and `GET /user/repos` on `github.com`. It checks the account on each page and filters for active, non-fork repositories you own with `main` as the default branch. If the search reaches 20 full pages of 100 repositories, enter the name manually.

Browsing needs neither Docker nor Pi. It doesn’t read or change profiles, schedules or approvals. It doesn’t save the list or change your sign-in.

## Shared schedule

All enabled projects in all profiles on this Mac share one schedule. By default, Upkeep checks them at 18:00 local time on 1 January, 1 April, 1 July and 1 October. You can change the time and choose weekly (Monday), monthly (the first day) or quarterly checks.

You can save the schedule before you enable any projects. A change applies at the next scheduled time. It does not start a check, enable a project or change publishing permissions. If you change the schedule after a trial, run a new trial before you enable that project. Pending reviews remain available. You can still preview a project at any time.

Before an upgrade, disable automation for all projects in all profiles, including projects with separate schedules. If you already upgraded, disable the old automations in each profile. Run new trials to enable them with the shared schedule. Only explicit activation can replace an unchanged old job, and only when no projects remain enabled. Changing the shared schedule later does not require new trials for enabled projects.

## Project requirements

Upkeep checks your GitHub CLI and Pi sign-ins locally in the background. A preview or trial starts only when you request it. Upkeep reads the repository’s `main` branch on GitHub, not the local project folder. It accepts only repositories you own and rejects forks, redirects and organisations.

- Use private, named `package.json` files with two-space indentation and a final newline. Use public npm dependencies with simple versions, optionally prefixed by `~` or `^`.
- Pin `yarn@4.18.1` or `yarn@4.19.0` in `packageManager`. An optional Corepack SHA-224 or SHA-512 suffix must match the release. Keep the corresponding `yarn.js` in `~/.cache/node/corepack/v1/yarn/<version>/`. Upkeep checks its SHA-256 digest before use.
- Commit a Yarn 4 lockfile and set `nodeLinker: node-modules` in `.yarnrc.yml`. Custom registries, plugins, package extensions and resolutions are unsupported. Upkeep can check one fixed root patch in `.yarn/patches/`. It holds that package, native packages, navigation libraries, TypeScript and selected database and authentication packages.
- Set `.nvmrc` to `24`, `24.21.0`, `26` or `26.15.1`. Make the matching official Node Bookworm image available locally. These container versions are independent of the Mac’s Node version. See `src/integrations/docker.ts` for the exact image digests and `src/maintenance/dependencies.ts` for the Yarn digests.
- For React, use a standalone app or simple two-level workspaces such as `sites/store` and `libs/*`. Use lower-case names and paths. Each private member needs a unique package name and exactly one matching path. Use `workspace:*` for local dependencies and `nmHoistingLimits: workspaces` in the Yarn settings. The root build must run `yarn workspace <name> build`. That member must run `vite build`. For publication, use one app. All other members must be libraries that the app links through `dependencies`, directly or indirectly. Use Reports only for separate builds, other Vite installations or members with their own `start`, `dev` or `preview` scripts.
- For Expo, use a standalone SDK 57 app with React and React Native. Upkeep compares public SDK metadata with installed versions and runs the offline Expo check. Missing managed ranges, exclusions or unsupported version formats block the check. Only Prettier, its supported ESLint integrations and Zod qualify for direct updates. Check affected flows on iOS or Android devices as applicable.

Start with **Reports only**. For publication, provide `typecheck`, `lint`, `format:check` and `test`. Supported commands include `tsc --noEmit`, `eslint .`, `prettier . --check` and `vitest run` or `jest` for Expo. React also needs a Vite build. If present, `db:check` must run `drizzle-kit check`. All tracked JS, JSX, TS and TSX `.test` and `.spec` files must pass without skipped tests.

The resolver uses public npm with scripts off. Upkeep defers a dependency family if a release is under 24 hours old. Project scripts run in separate offline containers. Upkeep checks the audit, warnings, test coverage, independent review and exact staged changes before publication. It supports one active GitHub workflow or named Vercel statuses, not both. A workflow must pass on a push to the exact `main` commit. A push can start deployments or migrations.

## Automatic review

The service builds a checklist from the project type and the dependency names in the checked manifests. `src/maintenance/policy.ts` supplies the instructions. `src/agents/codex.ts` sends the evidence to the reviewer using Pi’s Codex connection. No manual handoff, interactive Pi session or subagent is required.

- React reviews cover rendering, dependencies and browser behaviour. Vite adds build targets, plugins, environment variables and assets. Vitest adds test discovery, mocks and coverage.
- Expo reviews compare the public and offline SDK checks. Navigation, native UI and storage packages add checks for affected flows, platform compatibility and existing data.
- Only built-in topics become system instructions. Project notes and custom prompts go to a separate review as untrusted data. They cannot replace the independent verdict or authorise a push.

Review topics describe what the reviewer should consider, not proof of a browser or device test.

## Troubleshooting

- **Tool unavailable:** check the versions, permissions, Corepack cache, Docker context and local images above. Do not put credentials in project notes or prompts.
- **Installation changed:** disable maintenance for affected projects before another trial. Upkeep checks the app signature, the approved scripts and the selected Node digest before a scheduled start. A trial can skip a broken CLI and select a compatible installation. Later checks must use the same installation. Changes to recognised tools or validation settings require a fresh trial. Only explicit activation can register the job.
- **Uncertain push:** do not repeat it. Check GitHub and the deployment against the commit in the report. Keep the private state under `~/Library/Application Support/Upkeep Service` intact. Use the app’s emergency disable option if the service cannot start.
