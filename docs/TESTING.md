# Testing Lookout

Build: 0.1.0 (6), local testing preview. This milestone includes real monitoring, layout, and reviewed single-process stopping for supported development runtimes. Project shutdown and verified browser sessions are not available yet.

## Launch

```sh
./scripts/run.sh --window
```

Quit Lookout before rebuilding the bundle. The command above opens the persistent window; opening `build/Lookout.app` from Finder also reveals it. First launch opens a window automatically. A later fresh launch with `--show` opens the popover, while reopening an already running app reveals its existing window. The same Project outline layout is available from the binoculars menu-bar icon after closing the window. The window keeps its search, selected details, and project expansion state while you switch to another app.

The bundle is locally signed for this Mac. Notarized distribution, Intel, and earlier macOS runtime compatibility remain separate checks.

## Create disposable activity

In a terminal at the repository root:

```sh
python3 scripts/test-workspace.py
```

This starts two HTTP servers on unused loopback ports and a worker with no ports. It prints their URLs and PIDs. Project folders are temporary and separate from your existing repositories. No packages are installed, no project files are served, and no existing activity is stopped. Each server returns a fixed test page.

The workspace cleans up after 20 minutes, on Control-C, or when you type `q` followed by Return. Type `a`, `b`, or `w` followed by Return to stop only the Alpha server, Beta server, or worker. Cleanup targets only the subprocess handles created by this script. A child deadline bounds lifetime if the parent is unexpectedly lost.

Use `--duration 60` for a shorter session or `--check` to verify both HTTP responses, isolated exit, and cleanup immediately.

## Review checklist

1. Search for **Lookout Test**. There should be two project groups: Alpha contains a server and a worker; Beta contains one server. Servers display the ports printed by the script. A scan may need several seconds to finish.
2. Search by either port or PID. Only matching activity should remain. Clear search to restore both groups. Collapsing and expanding a project should preserve the surrounding list position.
3. Open a server's details. Memory, CPU, and runtime appear in the summary strip; ports and **Local only** bindings appear next. Check **Detected** project association, then expand **Process details** for current identity, owner, executable, and working directory. Use **Open service → Open HTTP** to see its test page. Long commands and paths should wrap within their cards without horizontal clipping. A worker's ports card should say **No open ports**.
4. Inspect the **Command** card and its **Redacted** badge. The fixture has a synthetic token flag; its value must appear hidden. **Copy command** should briefly show **Copied** and copy the same redacted text. The worker should have no sockets and should remain visible in Projects.
5. With Alpha server details selected, type `a` + Return in the fixture terminal. After refresh, details should say **No longer observed** and retain their last values with a notice. Final runtime should be unavailable, and **Change project…** should disappear. Beta and the worker must remain. Back returns to the current project list. This tests observed exit; it does not test an in-app stop control.
6. Press Command-K from details or Preferences to return to search. Command-R refreshes. Escape backs out of Preferences/details, then clears search, then closes the interface. Copy and paste work in the search field.
7. Open Preferences, change **While visible** to five seconds, and verify the selection persists after quitting and reopening. Change it back if desired. Fully cover, hide, minimize, or close the window; monitoring should use **In background**. A partially visible window keeps the visible cadence. Reveal it again; the outline should immediately use the latest collected snapshot and refresh if due. Check both interval menus show the selected value, **Copy diagnostics** briefly confirms **Copied**, and **Coming later** expands without clipping. On shorter displays, the cards scroll while the version and Quit footer stay visible.
8. Close the window, open the menu-bar popover, and choose **Keep window open** from its overflow menu. Switch to another app; the window should stay open. Finder reopen should reveal the existing window. Quit Lookout; test servers must keep responding until the fixture script cleans them up.
9. Switch the capsule tabs with Command-1 (Projects), Command-2 (Automation), and Command-3 (All processes). With a tab focused, Left/Right changes the selection. Exactly one tab should be selected and exposed as selected to accessibility. The glass pill should slide within the track without moving the labels. Clicking or focusing a tab should not add a colored focus border.
10. Review both system appearances, Reduce Transparency, Increase Contrast, Reduce Motion, keyboard focus, and VoiceOver labels. The selected tab uses Liquid Glass on macOS 26 and later, with a solid outlined fallback on earlier systems or when transparency is reduced or contrast increased. Motion reduction disables the selection animation. These require native interactive checks on the test Mac; automated collectors and offscreen renders do not establish accessibility acceptance.
11. Check SF Rounded typography in the outline, filters, details, command/path text, and Preferences, plus SF Symbols for the interface icons. Ports, memory, CPU, and runtime should retain stable digit widths. Long values must still wrap after the font change.

Debug builds accept `--light` or `--dark` for an app-only appearance override, and `--opaque-controls` to inspect the solid tab fallback without changing system preferences. Liquid Glass is composited by the window server, so inspect its final appearance in a live window; the existing offscreen `--capture` path omits the glass layer.

## Report a finding

Choose **Copy diagnostic summary** from the overflow menu or Preferences. It includes app/system versions, collection state, cadence, availability counts, and timings. It excludes process names, PIDs, project paths, commands, provider error strings, and collection notice text. Include what you clicked, what happened, and what you expected alongside the summary.

## Automated verification

```sh
swift test
python3 scripts/test-workspace.py --check
./scripts/build-app.sh release
codesign --verify --deep --strict --verbose=2 build/Lookout.app
```

The Swift integration suite runs the same temporary two-project workspace, verifies collector grouping, port/PID search matching, listener bindings, worker discovery, redaction, and the isolated exit of Alpha. Other tests cover collection failures, stale snapshot retention, subprocess bounds, attribution conflicts, and monitoring lifecycle. Pointer interaction, focus, popover geometry, and VoiceOver still require the native checklist above.

Collection-helper safety tests also cover timeout, cancellation, output overflow, a helper ignoring SIGTERM, exit before cleanup, spent-handle rejection, sibling isolation, fallback reaping, concurrent short-lived commands, invalid commands, and embedded NUL rejection. Helpers are spawned through exclusive native child handles and only the owning worker may signal or reap them. The tests never use a cached PID for fallback termination.

## Reviewed process stopping

Use only the disposable workspace above for shutdown checks. Select the Alpha server; from the menu-bar popover, choose **Review in window…** to carry the selection into the persistent window without stopping it. Open **Stop process…** there and inspect the PID and executable. The review includes one process only. Press Return or Escape to cancel; Alpha, Beta, and the worker should remain. Reopen the review and explicitly click **Stop process**. The result should report Stopped and retain the selected process details after it disappears. Beta and the worker must remain available. The action never stops a whole project, browser session, or process tree.

For a target that ignores ordinary termination, the result must say Still running and offer **Force Quit…** through a second review. There is no automatic escalation. Force requires fresh native validation of the same reviewed generation and remains unavailable after an inspection failure or changed identity. A review expires after 60 seconds. A successful signal alone is not a stopped result; failed inspection reports an unavailable outcome.

Native tests exercise disposable listeners, sibling isolation, ignored SIGTERM, separate Force Quit, stale lifetime/boot/owner/executable data, an exec in the same PID, and kernel rejection of an incorrect process generation. Controller and app-model tests cover review cancellation, expiry, duplicate requests, preparation without signals, observation failures, and retained outcomes. These establish local behavior on the test Mac; earlier macOS, Intel, Developer ID distribution, full VoiceOver, and the complete reference workload remain separate checks.

## Performance endurance and window coverage

```sh
python3 scripts/endurance-check.py --seconds 1800
LOOKOUT_NATIVE_VISIBILITY=1 swift test --filter NativeVisibilityTests
```

The endurance script runs an optimized, opt-in test with the real collector and two native SwiftUI hosts. It alternates simulated foreground/background visibility every minute, rotates a temporary project server and worker every five seconds, and records aggregate memory, file-descriptor counts, scan counts, and CPU including collection helpers. The server binds ephemeral loopback TCP and UDP ports. Only owned fixtures and test processes are stopped; temporary projects are removed on exit. Existing Lookout and development processes remain running.

Results are saved under ignored `.build/performance-followup/endurance/`: `samples.jsonl`, `summary.json`, `tests.log`, and `cleanup.json`. Use `--output` for a separate run, or `--seconds 60` for a smoke check. Builds use an isolated `.build/endurance-check` directory so development builds can continue; `--scratch-path` overrides it. Reports contain aggregate counts and the test host PID, without monitored commands or paths. Checks reject scan errors observed at sampling, growing identity/disclosure state, missing fixture discovery, excessive memory growth after warmup, and descriptor growth. The memory limit is a generous regression tripwire, not proof that every allocation is reclaimed; use heap tools and compare the sample trend as well.

The native hosts remain offscreen, so this measures the model and native view lifecycle with simulated visibility, not interactive scrolling or the shipping app's complete foreground CPU. The separate compositor check briefly shows two small windows to verify real coverage, reveal, and close transitions. Both opt-in tests are skipped by the ordinary test suite. Neither check establishes earlier macOS/Intel compatibility or sleep/wake behavior.
