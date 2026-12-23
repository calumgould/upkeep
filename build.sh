#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
bin=$(swift build -c release --show-bin-path)
app=.build/Upkeep.app
icons=.build/Upkeep.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"

install -m 755 "$bin/Upkeep" "$app/Contents/MacOS/Upkeep"
install -m 644 Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/* "$app/Contents/Resources/"
swift Tools/Icon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/Upkeep.icns"

plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
echo "Built $PWD/$app"
