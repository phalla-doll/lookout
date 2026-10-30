#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-debug}"
if [[ $# -gt 2 || ( "$configuration" != debug && "$configuration" != release ) ]]; then
    echo 'Usage: scripts/build-app.sh [debug|release] [app-path]' >&2
    exit 2
fi
swift build -c "$configuration" --product Lookout
binary_directory="$(swift build -c "$configuration" --show-bin-path)"
app_directory="${2:-$PWD/build/Lookout.app}"
mkdir -p "$app_directory/Contents/MacOS"
mkdir -p "$app_directory/Contents/Resources"
cp "$binary_directory/Lookout" "$app_directory/Contents/MacOS/Lookout"
cp Resources/Info.plist "$app_directory/Contents/Info.plist"
cp Resources/AppIcon.icns "$app_directory/Contents/Resources/AppIcon.icns"
# Local ad-hoc signing exercises hardened-runtime behavior; it is not a distribution identity.
codesign --force --sign - --options runtime "$app_directory"
echo "$app_directory"
