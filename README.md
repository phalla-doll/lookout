# Lookout

A native macOS menu-bar app for seeing which ports, development servers, workers, and automation processes are running across your projects.

The first implementation uses the **Project outline** layout from the UI studies: a compact SwiftUI interface inside an AppKit status-item popover.

## Run locally

Requires Xcode with Swift 6 and the macOS SDK. The deployment target is macOS 14; runtime verification so far is on macOS 27.2, Apple silicon. Earlier releases and Intel Macs still need compatibility checks.

```sh
./scripts/run.sh
```

This builds a locally signed app at `build/Lookout.app`, launches it, and opens the popover. Look for the binoculars icon in the menu bar. The app has no Dock icon. Closing the popover keeps monitoring active; use the overflow menu to quit Lookout.

For a release build:

```sh
./scripts/build-app.sh release
open build/Lookout.app --args --show
```

The bundle is ad-hoc signed with hardened runtime for local development. Developer ID signing and notarization remain release work. The build uses the host architecture.

## Implemented

- Real process discovery, TCP listeners, and separately labeled UDP bindings.
- Project and worktree grouping from accessible working directories, observed parent inference, and temporary manual folder assignments.
- Project disclosure, search by project/name/PID/port, Automation and All processes filters.
- Inline details for identity, owner, executable, redacted command, working directory, runtime, first seen, resources, and binding addresses.
- Explicit HTTP/HTTPS opening for a selected TCP listener, Finder reveal, and copying redacted details.
- Cached snapshots, non-overlapping collection, bounded subprocesses, stale/error states, and polling backoff.
- Adjustable polling preferences: 3 seconds while open and 30 seconds while closed by default.

This is a **read-only prototype**. Stop controls are disabled. Session-specific agent-browser discovery and shutdown, verified helper grouping, Shared assignments, saved rules, history, and launch at login are not implemented yet. Generic headless browsers can be recognized from accessible launch arguments; exact sessions and chat threads are not inferred.

Unavailable fields remain unavailable. The app does not request administrator access or broad privacy permissions, collect environment values as a separate source, persist activity history, or send telemetry. Command redaction covers documented formats; unsupported shell/inline-code commands are hidden, and arbitrary secrets in unknown positional arguments cannot be guaranteed to be recognized.

## Verify

```sh
swift test
swift run lookout-inspect
swift run -c release lookout-inspect --benchmark 600 --interval 30
```

The inspector emits aggregate coverage and performance metrics only. Tests use disposable local fixture processes and cover TCP/UDP discovery, workers without ports, observed exits, identity distinctions, credential redaction, attribution conflicts, worktrees, bounded subprocesses, and snapshot retention after failure.

## Project documentation

- [Product requirements](docs/PRD.md)
- [Interface design brief](docs/DESIGN.md)
- [Technical spike results and remaining checks](docs/SPIKE.md)
- [Interactive UI layout studies](ui-preview.html) — standalone HTML with three variations; open directly in a browser.

The next milestone is automation adapters and verified targeted controls. Full interactive keyboard/VoiceOver checks, broader OS coverage, distribution permissions, and the complete release acceptance scenarios remain open; see the spike report for measured results and limits.
