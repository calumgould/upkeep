#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

version=${1:-}
if [[ ! $version =~ ^[1-9][0-9]{0,3}\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)$ ]]; then
    echo 'Usage: scripts/release.sh 1.0.0' >&2
    exit 1
fi

key=${SPARKLE_PUBLIC_KEY:-}
if [[ -n $key || ${GITHUB_ACTIONS:-} == true ]]; then
    [[ $key =~ ^[a-zA-Z0-9+/]{43}=$ ]] || { echo 'Set SPARKLE_PUBLIC_KEY to the Sparkle public key.' >&2; exit 1; }
fi

[[ $(uname -m) == arm64 && $(node -v) == "v$(<.nvmrc)" ]] || { echo 'Use Apple silicon and the Node version in .nvmrc.' >&2; exit 1; }
mkdir -p .build
work=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
out=${RELEASE_DIR:-"$work/release"}
mkdir "$out"
name="Upkeep-$version-arm64.dmg"

(
    cd Engine
    corepack yarn install --immutable
    corepack yarn typecheck
    corepack yarn lint
    corepack yarn format:check
    corepack yarn test
)
(cd App && xcrun swift-format lint --strict --recursive Upkeep UpkeepTests)
xcrun swift-format lint --strict scripts/dmg/background.swift

build=(xcodebuild -project App/Upkeep.xcodeproj -scheme Upkeep -destination platform=macOS
    -derivedDataPath App/DerivedData -onlyUsePackageVersionsFromResolvedFile
    SWIFT_TREAT_WARNINGS_AS_ERRORS=YES SWIFT_SUPPRESS_WARNINGS=NO)
"${build[@]}" -configuration Debug test
"${build[@]}" -configuration Release ARCHS=arm64 MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$version" \
    UPKEEP_SPARKLE_PUBLIC_KEY="$key" build

app="$PWD/App/DerivedData/Build/Products/Release/Upkeep.app"
plist="$app/Contents/Info.plist"
[[ $(plutil -extract CFBundleVersion raw "$plist") == "$version" ]]
[[ $(plutil -extract CFBundleShortVersionString raw "$plist") == "$version" ]]
[[ $(plutil -extract SUPublicEDKey raw "$plist") == "$key" ]]
[[ $(plutil -extract SURequireSignedFeed raw "$plist") == true ]]
[[ $(plutil -extract SUVerifyUpdateBeforeExtraction raw "$plist") == true ]]
[[ $(plutil -extract SUFeedURL raw "$plist") == https://github.com/calumgould/upkeep/releases/latest/download/appcast.xml ]]
[[ $(lipo -archs "$app/Contents/MacOS/Upkeep") == arm64 ]]
otool -l "$app/Contents/MacOS/Upkeep" | grep -F 'path @executable_path/../Frameworks '
test -d "$app/Contents/Frameworks/Sparkle.framework"
test -s "$app/Contents/Resources/ThirdPartyNotices.txt"
cmp Engine/container/Containerfile "$app/Contents/Resources/Setup/Containerfile"
codesign --verify --deep --strict --verbose=2 "$app"

python3 -m venv "$work/tools"
PIP_CONFIG_FILE=/dev/null "$work/tools/bin/python" -m pip --isolated install --disable-pip-version-check \
    --index-url https://pypi.org/simple --only-binary=:all: --require-hashes -r scripts/dmg/requirements.txt
xcrun swift scripts/dmg/background.swift "$work"
"$work/tools/bin/dmgbuild" -s scripts/dmg/settings.py -D "app=$app" -D "background=$work/background.png" Upkeep "$out/$name"

hdiutil verify "$out/$name"
mount="$work/mounted"
mkdir "$mount"
diskutil image attach --readOnly --nobrowse --mountPoint "$mount" "$out/$name"
trap 'diskutil eject "$mount"' EXIT
test "$(readlink "$mount/Applications")" = /Applications
test -s "$mount/.DS_Store"
codesign --verify --deep --strict "$mount/Upkeep.app"
cmp "$plist" "$mount/Upkeep.app/Contents/Info.plist"
diskutil eject "$mount"
trap - EXIT
(cd "$out" && shasum -a 256 "$name" > SHA256SUMS)
echo "Built $out/$name"
