#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-../Luma.app}/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
export MACOSX_DEPLOYMENT_TARGET=14.0
clang -O2 -fmodules -Ivendor/m1ddc/headers vendor/m1ddc/sources/*.m -framework CoreDisplay -framework Foundation -framework IOKit -framework CoreGraphics -o "$app/MacOS/m1ddc"
clang -Wall -O2 -fobjc-arc -framework Cocoa -framework Carbon Luma.m -o "$app/MacOS/Luma"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/Luma.iconset"
clang -fobjc-arc -framework Cocoa Icon.m -o "$tmp/icon"
"$tmp/icon" "$tmp/Luma.iconset"
iconutil -c icns "$tmp/Luma.iconset" -o "$app/Resources/Luma.icns"
cp vendor/m1ddc/LICENSE "$app/Resources/m1ddc-LICENSE.txt"
cp Info.plist "$app/"
codesign -fs - "$app/MacOS/m1ddc"
codesign -fs - "$(dirname "$app")"
