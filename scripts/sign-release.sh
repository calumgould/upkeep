#!/bin/bash
set -euo pipefail

# Keep the signing key out of child environments and command arguments.
key=${SPARKLE_PRIVATE_KEY:?Set the Sparkle private key in the release environment}
unset SPARKLE_PRIVATE_KEY
version=${1:?Supply the release version}
tools=${2:?Supply the path to Sparkle bin}
cd "${RELEASE_DIR:?Supply the release directory}"
name="Upkeep-$version-arm64.dmg"
test -s "$name"
test ! -e appcast.xml
shasum -a 256 -c SHA256SUMS
prefix="https://github.com/calumgould/upkeep/releases/download/v$version/"
printf '%s\n' "$key" | "$tools/generate_appcast" --ed-key-file - --maximum-deltas 0 \
    --download-url-prefix "$prefix" --link 'https://github.com/calumgould/upkeep' .

signature=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' appcast.xml)
test -n "$signature"
test "$(xmllint --xpath 'string(/rss/channel/*[local-name()="bundleIdentifier"])' appcast.xml)" = com.calumgould.Upkeep
test "$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' appcast.xml)" = "$prefix$name"
test "$(xmllint --xpath 'string(/rss/channel/item/*[local-name()="version"])' appcast.xml)" = "$version"
printf '%s\n' "$key" | "$tools/sign_update" --ed-key-file - --verify "$name" "$signature"
printf '%s\n' "$key" | "$tools/sign_update" --ed-key-file - --verify appcast.xml
shasum -a 256 "$name" appcast.xml > SHA256SUMS
