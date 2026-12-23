#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
bin=$(swift build -c release --show-bin-path)
stage=$(mktemp -d .build/upkeep.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app=$stage/Upkeep.app
icons=$stage/Upkeep.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"

install -m 755 "$bin/Upkeep" "$app/Contents/MacOS/Upkeep"
install -m 644 Info.plist "$app/Contents/Info.plist"
swift Tools/Icon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/Upkeep.icns"

plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
if [[ -e .build/Upkeep.app || -L .build/Upkeep.app ]]; then
    mv .build/Upkeep.app "$stage/previous.app"
fi
mv "$app" .build/Upkeep.app
echo "Built $PWD/.build/Upkeep.app"
