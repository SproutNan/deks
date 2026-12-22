#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
mkdir -p .build
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
output="$stage/屏幕标签.app"
mkdir -p "$output/Contents/MacOS" "$output/Contents/Resources"
cp Info.plist "$output/Contents/"
xcrun swiftc -O -swift-version 6 -parse-as-library App.swift DisplayLabel.swift LabelPanel.swift \
    -o "$output/Contents/MacOS/ScreenLabels"
xcrun swift Icon.swift "$output/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$output"
codesign --verify --strict "$output"
ditto --norsrc --noextattr "$output" ".build/屏幕标签.app"
echo "$PWD/.build/屏幕标签.app"
