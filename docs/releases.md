# Release Upkeep

The [release workflow](../.github/workflows/release.yml) publishes stable `vX.Y.Z` tags from `main` in the public `calumgould/upkeep` repository. It skips private repositories and forks. It does not use Apple credentials, notarisation or a paid Apple membership. Users may see a [macOS warning](setup.md#install-from-a-disk-image).

## Preview locally

Use the [build tools](setup.md#build-and-test), Python 3.11 or later with `venv`, and the Node version in `.nvmrc`. From the repository root:

```sh
bash scripts/release.sh 1.0.0
```

The script tests the app and engine, builds an Apple silicon release, and creates a Finder disk image. It installs pinned packaging tools in a temporary virtual environment under `.build`. It mounts the DMG read-only, verifies the app signature and Applications shortcut, then ejects it. The final line prints the path to the DMG. Without `SPARKLE_PUBLIC_KEY`, this is a local preview with updates disabled. The script never creates tags or publishes anything.

## One-time GitHub setup

1. Review the full commit history, including author email addresses, and previous Actions logs before making the repository public. Decide how you want to license the source. Bundled dependency licences are in [ThirdPartyNotices.txt](../App/Upkeep/ThirdPartyNotices.txt).
2. Protect `main`, the release workflow and `v*` tags. Only trusted maintainers should be able to publish. Create the GitHub Actions environment `release`, restricted to release tags. The build job has read access. Only the publish job needs write access and the signing secret.
3. Generate one [Sparkle signing key](https://sparkle-project.org/documentation/) on a trusted Mac. Store a secure backup. Keep using the same key for every release. The private key never belongs in source control, the app or build logs.

After a local build, run these commands from the repository root. `generate_keys` stores the key in your login Keychain. Add the **public** key as a repository Actions variable, not an environment variable. Store the **private** key as a secret in the `release` environment.

```sh
(
  set -eu
  umask 077
  tools=App/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin
  "$tools/generate_keys" --account com.calumgould.Upkeep
  public=$("$tools/generate_keys" --account com.calumgould.Upkeep -p)
  gh variable set SPARKLE_PUBLIC_KEY --repo calumgould/upkeep --body "$public"
  dir=$(mktemp -d)
  trap 'rm -f "$dir/key"; rmdir "$dir"' EXIT
  "$tools/generate_keys" --account com.calumgould.Upkeep -x "$dir/key"
  gh secret set SPARKLE_PRIVATE_KEY --repo calumgould/upkeep --env release < "$dir/key"
)
```

## Publish

Start on a clean, reviewed `main` that matches GitHub. Choose a higher version for each release. The supported format is three numbers: major 1–9999, minor and patch 0–99, without leading zeros. The tag supplies both app version fields.

```sh
git tag -a v1.0.0 -m 'Upkeep 1.0.0'
git push origin v1.0.0
```

**Pushing the tag publishes automatically.** GitHub Actions uses standard `xcode-27` Apple silicon runners. It runs the local release script with the public key, then transfers the DMG and checksum to a fresh runner. The signing step verifies the pinned Sparkle tools, signs the DMG for Sparkle and signs `appcast.xml`. Both signatures must verify before GitHub publishes the DMG, feed and `SHA256SUMS`.

The app reads `https://github.com/calumgould/upkeep/releases/latest/download/appcast.xml`. Each feed points to the full DMG on its specific tag, so users can skip releases. Keep the latest release and its assets available. If publication stops during upload, check for a partial draft before retrying. Don’t overwrite published assets or reuse a released version.

After publishing, test a browser download on a clean Mac, then **Check for Updates…** from the previous published build. A local preview cannot test the live feed. When upgrading Sparkle, update the package pin, the verified tools download and checksum in the workflow, and the bundled notices together.
