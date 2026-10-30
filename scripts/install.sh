#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -gt 1 ]]; then
    echo 'Usage: scripts/install.sh [applications-directory]' >&2
    exit 2
fi
if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
    echo 'Usage: scripts/install.sh [applications-directory]'
    echo 'Builds a release, installs Lookout (default: /Applications), and opens its window.'
    exit 0
fi

install_root="${1:-/Applications}"
mkdir -p "$install_root"
install_root="$(cd "$install_root" && pwd)"
if [[ ! -w "$install_root" ]]; then
    echo "Cannot write to $install_root. Install for your user without sudo:" >&2
    echo '  ./scripts/install.sh "$HOME/Applications"' >&2
    exit 1
fi

destination="$install_root/Lookout.app"
if [[ -L "$destination" ]]; then
    echo "Refusing to replace a symbolic link: $destination" >&2
    exit 1
fi
if [[ -e "$destination" ]]; then
    installed_identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$installed_identifier" != com.phalladoll.lookout ]]; then
        echo "Another item already exists at $destination; leaving it in place." >&2
        exit 1
    fi
fi

install_workspace="$(mktemp -d "$install_root/.lookout-install.XXXXXX")"
previous_app="$install_workspace/Previous.app"
cleanup() {
    local result=$?
    if [[ $result -ne 0 && -d "$previous_app" && ! -e "$destination" ]]; then
        mv "$previous_app" "$destination"
    fi
    rm -rf "$install_workspace"
}
trap cleanup EXIT

# Finish and verify the new bundle before interrupting the running copy.
./scripts/build-app.sh release "$install_workspace/Lookout.app"
codesign --verify --deep --strict "$install_workspace/Lookout.app"

# Request a normal application quit, preserving preferences and other processes.
/usr/bin/swift - <<'SWIFT'
import AppKit

let applications = NSRunningApplication.runningApplications(withBundleIdentifier: "com.phalladoll.lookout")
for application in applications where !application.isTerminated {
    guard application.terminate() else {
        fputs("Could not quit Lookout. Quit it from its menu and run the installer again.\n", stderr)
        exit(1)
    }
}
let deadline = Date().addingTimeInterval(10)
while applications.contains(where: { !$0.isTerminated }) && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
guard applications.allSatisfy(\.isTerminated) else {
    fputs("Lookout is still running. Quit it from its menu and run the installer again.\n", stderr)
    exit(1)
}
SWIFT

if [[ -e "$destination" ]]; then
    mv "$destination" "$previous_app"
fi
mv "$install_workspace/Lookout.app" "$destination"
echo "Installed: $destination"
open "$destination" --args --window
