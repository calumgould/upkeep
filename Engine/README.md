# Upkeep engine

This TypeScript engine downloads repositories and gives Pi a disposable workspace for the [Upkeep Mac app](../README.md). All [run modes](../docs/projects.md#run-modes) check proposed changes in a fresh container and save reports. Only **Open Pull Request** can publish automatically, with prior approval for the account and repository on this Mac.

## Local setup

Use Node.js 26.15.1 and Corepack. From `Engine/`, run:

```sh
corepack yarn install --immutable
corepack yarn test
corepack yarn build
```

The tests use fixtures. They don’t need a GitHub account, Pi or Apple Container.

See [How runs work](../docs/engine.md) and [Build and test](../docs/setup.md#build-and-test).
