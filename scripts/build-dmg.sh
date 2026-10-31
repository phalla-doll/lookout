#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -gt 0 ]]; then
    echo 'Usage: scripts/build-dmg.sh' >&2
    if [[ $# -eq 1 && ( "$1" == --help || "$1" == -h ) ]]; then
        exit 0
    fi
    exit 2
fi

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
build_number="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist)"
architecture="$(uname -m)"
artifact_name="Lookout-$version-$build_number-macos-$architecture.dmg"
release_directory="$PWD/build/releases"
mkdir -p "$release_directory"
workspace="$(mktemp -d "$PWD/build/.lookout-dmg.XXXXXX")"
trap 'rm -rf "$workspace"' EXIT

staging="$workspace/staging"
mkdir -p "$staging"
./scripts/build-app.sh release "$staging/Lookout.app"
codesign --verify --deep --strict --verbose=2 "$staging/Lookout.app"
plutil -lint "$staging/Lookout.app/Contents/Info.plist"
ln -s /Applications "$staging/Applications"
cat > "$staging/Read Me.txt" <<EOF
Lookout $version ($build_number) - testing preview

Requires macOS 14 or later. Architecture: $architecture.

Installation
1. Quit any running Lookout copy before updating.
2. Drag Lookout.app to Applications.
3. Eject this disk image and open Lookout from Applications.

This preview is ad-hoc signed, without Developer ID signing or Apple
notarization. macOS may block the first launch. If you trust this download,
follow Apple's instructions for opening an unnotarized app:
https://support.apple.com/en-us/102445

Only approve Lookout itself in System Settings > Privacy & Security;
do not disable Gatekeeper globally.

Closing the activity window keeps Lookout running in the menu bar.
Use the overflow menu or Command-Q to quit.

Releases and documentation: https://github.com/phalla-doll/lookout
EOF

# Build in a temporary location so an interrupted build preserves prior artifacts.
hdiutil create -volname "Lookout $version ($build_number)" \
    -srcfolder "$staging" -fs HFS+ -format UDZO "$workspace/$artifact_name"
hdiutil verify "$workspace/$artifact_name"
mv -f "$workspace/$artifact_name" "$release_directory/$artifact_name"
(
    cd "$release_directory"
    shasum -a 256 "$artifact_name" > "$workspace/$artifact_name.sha256"
)
mv -f "$workspace/$artifact_name.sha256" "$release_directory/$artifact_name.sha256"
echo "DMG: $release_directory/$artifact_name"
echo "SHA-256: $release_directory/$artifact_name.sha256"
