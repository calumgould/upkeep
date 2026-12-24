# Preview engine

The [Upkeep Mac app](../README.md) uses this TypeScript engine to download repositories, give Pi a disposable workspace and save reports.

## Local setup

Use Node.js 26.15.1 and Corepack. From `Engine/`, run:

```sh
corepack yarn install --immutable
corepack yarn test
corepack yarn build
```

The tests use fixtures. They don’t need a GitHub account, Pi or Apple Container.

See [How previews work](../docs/engine.md) and [Build and test](../docs/setup.md#build-and-test).
