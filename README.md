![Lookout — Your local development activity, in one clear view. Ports, processes, and projects.](Resources/Brand/ReadmeBanner.png)

<p align="center">
  <img src="Resources/Brand/Lookout.png" width="96" height="96" alt="Lookout Beacon logo">
</p>

<h1 align="center">Lookout</h1>

<p align="center">
  A native macOS menu-bar app for seeing which ports, development servers, workers, and automation processes are running across your projects.
</p>

<p align="center">
  <a href="https://github.com/phalla-doll/lookout/releases/tag/v0.1.0-alpha.6">Download the preview</a> ·
  <a href="#run-locally">Run locally</a> ·
  <a href="docs/TESTING.md">Testing guide</a>
</p>

The current implementation uses the **Project outline** layout from the UI studies: a compact SwiftUI interface shared by an AppKit menu-bar popover and a persistent activity window. Source version **0.1.0 (8)** adds read-only agent-browser session daemon labels alongside optional launch at login and reviewed stopping of individual supported development runtimes and project batches. The published download above remains build 6 until the next release.

## Download the preview

Download the Apple silicon (`arm64`) DMG from [GitHub Releases](https://github.com/phalla-doll/lookout/releases). Releases require repository access while this repository is private.

Quit any running Lookout copy, open the DMG, drag **Lookout.app** into **Applications**, then eject the image and launch Lookout from Applications. The minimum deployment target is macOS 14; runtime verification so far is on macOS 27.2, Apple silicon. Intel binaries are not included in this release.

This preview is ad-hoc signed and **not notarized by Apple**. If macOS blocks its first launch and you trust the download, follow [Apple's instructions for opening an unnotarized app](https://support.apple.com/en-us/102445) using **System Settings → Privacy & Security → Open Anyway** for Lookout.

## Run locally

Requires Swift 6 and the macOS 26 SDK or later. CI selects Xcode 26.6; local runtime verification so far uses Xcode 27.0 on macOS 27.2, Apple silicon. The deployment target is macOS 14. Earlier releases and Intel Macs still need compatibility checks.

To install a regular app in `/Applications` and open its window:

```sh
./scripts/install.sh
```

This builds and verifies a release with the Beacon icon, quits any running Lookout copy, and installs `/Applications/Lookout.app`. Run the same command to update it; preferences are preserved. You can then launch it from Applications, Spotlight, or `open /Applications/Lookout.app`, independently of this repository. Closing its window keeps it in the menu bar.

In **Preferences → Startup**, **Launch at login** is off by default. Enable it from the installed copy in `/Applications` or `~/Applications`; a login launch keeps Lookout in the menu bar without opening its window. If macOS requires approval, use **Open Login Items Settings** and allow Lookout there. The switch reads macOS registration status, including changes made outside Lookout. Repository builds leave registration unavailable until installed. Disable the preference before removing an installed copy. Real sign-out/sign-in and update validation remain on the [testing checklist](docs/TESTING.md#launch-at-login).

For a user-only install without administrator access:

```sh
./scripts/install.sh "$HOME/Applications"
```

The installed app is locally ad-hoc signed for this Mac. Developer ID signing and notarization for distribution to other Macs remain release work.

For development:

```sh
./scripts/run.sh
```

Quit Lookout before rebuilding its bundle. This command builds a locally signed app at `build/Lookout.app` and launches it. First launch opens a window; a later fresh launch with `--show` opens the popover. Reopening an already running app reveals its activity window. Look for the binoculars icon in the menu bar. Closing the window returns Lookout to the menu bar and keeps monitoring active. Use the overflow menu or Command-Q to quit.

For a window that stays open while you test other apps:

```sh
./scripts/run.sh --window
```

The same layout and live state appear in both hosts. Use **Keep window open** in the overflow menu or Preferences, or reopen Lookout from Finder. The Dock icon appears while the window is open. Command-K focuses search, Command-R refreshes, Command-1/2/3 switches filters, and Escape steps back through details/search before closing the interface.

For the hands-on alpha checklist and disposable sample servers, see [Testing Lookout](docs/TESTING.md).

For a release build:

```sh
./scripts/build-app.sh release
open build/Lookout.app --args --show
```

The bundle is ad-hoc signed with hardened runtime for local development. Developer ID signing and notarization remain release work. The build uses the host architecture.

To build a compressed DMG with a drag-to-Applications link, installation notes, and a SHA-256 checksum:

```sh
./scripts/build-dmg.sh
```

The script builds and verifies a fresh release bundle in a temporary directory, then writes `build/releases/Lookout-0.1.0-8-macos-arm64.dmg` and its `.sha256` file on Apple silicon. The filename follows the bundle version, build number, and host architecture. It does not replace or quit your installed app.

The app icon uses the **Beacon** design: a porcelain lookout tower on a warm orange tile. The selected artwork is in `Resources/Brand/Lookout.png`; regenerate `Resources/AppIcon.icns` with `./scripts/build-icon.sh` after changing the artwork. The app build includes the icon for Finder and the Dock.

## Implemented

- Real process discovery, TCP listeners, and separately labeled UDP bindings.
- Project and worktree grouping from accessible working directories, observed parent inference, and temporary manual folder assignments.
- Project disclosure, search by project/name/PID/port, Automation and All processes filters.
- Rounded filter capsule with a sliding Liquid Glass selection on macOS 26+, solid accessibility/older-system fallback, and keyboard navigation.
- SF Rounded typography throughout the interface, with SF Symbols icons and fixed-width digits for changing measurements.
- Activity details with a resource summary, port and project cards, wrapped redacted commands, rounded actions, and expandable identity/executable/directory fields.
- Explicit HTTP/HTTPS opening for a selected TCP listener, Finder reveal, and copying redacted details.
- Cached snapshots and outline projections, individually lazy activity rows, non-overlapping collection, stale/error states, and polling backoff.
- Bounded collection helpers with exclusive child ownership, timeout escalation, cancellation cleanup, and pipe/exit readiness notifications.
- Reviewed single-process stopping with ownership/protection checks, generation-bound signalling, verified outcomes, duplicate-action prevention, and a separate Force Quit review after ordinary stop leaves the same target running.
- Reviewed project stopping from each project row, with full-snapshot scope, excluded-target reasons, concurrent requests, per-process outcomes, and separate Force Quit of original survivors.
- Adjustable polling preferences: 3 seconds while visible and 30 seconds in the background by default, including fully covered windows.
- Persistent activity window, first-launch visibility, Finder reopen, and copyable diagnostics with allowlisted aggregate counts only.
- Optional launch at login with macOS registration status, approval guidance, and background startup.
- Read-only discovery of agent-browser 0.39.4 session daemons, including namespaces, session search, identity evidence in details, and aggregate diagnostics.
- Directory-rule persistence and an explicit Shared association model, with app-state integration and focused tests. Creating and managing these assignments in the interface is the next implementation batch.

Stop is limited to ordinary-user processes running supported Node, Bun, Deno, Python, Ruby, PHP, and uvicorn executables. System/protected paths, Lookout and its ancestors, other users, unverifiable identities, browser activities, and databases remain unavailable. Individual reviews select one process. Project reviews list eligible processes from the full project snapshot, independently of search and filters, and show exclusions. Helpers are never added by ancestry, and replacement processes are excluded. Project scope is refreshed before confirmation executes; changed membership or user-association revisions require a new review. Up to 256 process reviews may be retained at once; excess targets are visibly excluded. Native metadata or signalling incompatibility disables the control without a PID-only fallback. Session shutdown, complete project shutdown including managed services, verified browser/helper membership, rule/Shared management controls, and history are not implemented yet. Session daemon labels do not establish browser or chat-thread ownership.

Session discovery reads bounded PID/version records from `~/.agent-browser` and its namespaces, then opens an empty local socket connection to check its kernel peer identity. It sends no browser commands, launches no daemon, and leaves stale files in place. Config, restore-state files, and other processes' environment values are not read. Unsupported versions, unsafe metadata, unavailable native identity, and ambiguous claims remain generic activity. Custom socket directories require Lookout itself to inherit `AGENT_BROWSER_SOCKET_DIR` or `XDG_RUNTIME_DIR`; another process's environment is not inspected. See the [session discovery checks](docs/TESTING.md#browser-session-discovery) for scope and fixtures.

Unavailable fields remain unavailable. The app does not request administrator access or broad privacy permissions, collect environment values as a separate source, persist activity history, or send telemetry. Command redaction covers documented formats; unsupported shell/inline-code commands are hidden, and arbitrary secrets in unknown positional arguments cannot be guaranteed to be recognized.

## Verify

```sh
swift test
swift run lookout-inspect
swift run -c release lookout-inspect --benchmark 600 --interval 30
```

The inspector emits aggregate coverage and performance metrics only. Tests use disposable local fixture processes and cover TCP/UDP discovery, workers without ports, observed exits, identity distinctions, credential redaction, attribution conflicts, worktrees, bounded subprocesses, and snapshot retention after failure.

The [GitHub Actions workflow](.github/workflows/verify.yml) runs completion-checked debug/release suites, the disposable workspace check, and ad-hoc signed DMG packaging with signature and checksum verification on `macos-26`. It uploads a seven-day testing artifact without publishing a release or using distribution credentials. The 2026-11-02 hosted run exposed an entry-point filename/compiler incompatibility; the local fix still needs a hosted pass. Native compositor/endurance, login-session, and accessibility checks remain explicit local checks; see the [verification runner](docs/TESTING.md#automated-verification).

## Project documentation

- [Product requirements](docs/PRD.md)
- [Remaining work and release plan](docs/ROADMAP.md)
- [Interface design brief](docs/DESIGN.md)
- [Hands-on testing guide](docs/TESTING.md)
- [Technical spike results and remaining checks](docs/SPIKE.md)
- [Interactive UI layout studies](ui-preview.html) — standalone HTML with three variations; open directly in a browser.

The current milestone is a testing preview with reviewed individual and project-batch controls for supported development runtimes. Next work covers persistent directory rules, Shared activity, target selection, verified browser/session controls, and local history; see the [execution plan](docs/ROADMAP.md#execution-batches). Full VoiceOver checks, broader OS coverage, Developer ID signing and notarization, distribution permissions, and the complete release acceptance scenarios remain open; see the spike report for measured results and limits.
