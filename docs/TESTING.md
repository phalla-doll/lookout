# Testing Lookout

Source build: 0.1.0 (8), local testing preview; published downloads remain build 6. This milestone includes real monitoring, layout, reviewed individual and project-batch stopping for supported development runtimes, optional launch at login, and read-only agent-browser session daemon labels. Target selection, Shared assignments, session shutdown, complete project shutdown including managed services, and verified browser/helper membership are not available yet. The [execution plan](ROADMAP.md#execution-batches) tracks the remaining implementation and validation work.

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

## Launch at login

Use an installed copy in `/Applications` or `~/Applications`. For isolated tests, use a separately signed bundle with a unique identifier and name so the installed Lookout registration and preferences are unaffected. Do not sign out while other work is running just to complete this checklist.

1. Open Preferences. A new copy must be off without automatically registering itself. A fresh macOS record can report no login item yet; enabling should register the installed copy. Repository and disk-image copies must show installation guidance and a disabled switch.
2. Enable **Launch at login**. The switch must reflect the returned macOS state. If approval is required, its accessible value and caption must explain that state, and **Open Login Items Settings** must open the system panel. Do not claim the app is eligible to run until macOS reports enabled.
3. Quit and relaunch, then reopen Preferences. Registration must remain visible. Disable it, confirm Off, and ensure monitoring continues. Rapid repeat interactions must not queue contradictory registration changes.
4. Change Lookout's state in System Settings while it is running, then return to Lookout or reopen Preferences. The switch must reflect macOS without automatically re-registering a disabled item.
5. With the feature enabled, perform a real sign-out/sign-in when convenient. Lookout must start once in the menu bar without showing a window or Dock icon. Open it explicitly from Finder; the activity window must appear. Disable login launch and repeat login to confirm it does not start. Check **Reopen windows when logging back in** separately so macOS session restoration is not mistaken for login registration.
6. Update the installed app at the same location while registration is enabled. Confirm its status and the next login launch, then disable registration. Repeat relevant checks with the Developer ID/notarized build before release.
7. Exercise registration/unregistration failure using the injected service tests; messages must explain the failure without raw framework diagnostics, and the switch must retain the actual system state. Review keyboard focus, VoiceOver, narrow-window scrolling, and both appearances for the Startup card.

On 2026-10-31, an isolated ad-hoc signed installed debug copy passed enable, registration persistence across quit/relaunch, disable, Finder-style reopen, and native dark-layout checks. Registration was switched off, the copy was closed and moved out of Applications, and its isolated preferences were removed. Synthetic Apple-event tests cover login/service launch intent and explicit launch flags. Actual sign-out/sign-in, external system approval changes, installed updates, full VoiceOver, and distribution signing remain pending.

## Automated verification

```sh
swift test
python3 scripts/verify-tests.py
python3 -m unittest discover -s scripts/tests -v
python3 scripts/test-workspace.py --check
./scripts/build-app.sh release
codesign --verify --deep --strict --verbose=2 build/Lookout.app
```

The Swift integration suite runs the same temporary two-project workspace, verifies collector grouping, port/PID search matching, listener bindings, worker discovery, redaction, and the isolated exit of Alpha. Other tests cover collection failures, stale snapshot retention, subprocess bounds, attribution conflicts, and monitoring lifecycle. Pointer interaction, focus, popover geometry, and VoiceOver still require the native checklist above.

`verify-tests.py` requires a nonempty passing Swift Testing report, a matching summary for every started run, and matching completion counts for every started suite, as well as a successful process exit. An empty/unfinished run cannot count as passed, including a later truncated run or a repeated suite name. Filtered empty bundles require explicit completion evidence and at least one bundle must report nonempty results. Logs are saved under `.build/verification-tests/<configuration>/`, with filtered checks separated from full suites.

If this terminal's ancestor metadata prevents native Stop tests from preparing their disposable targets, use the ordinary-user app context:

```sh
python3 scripts/verify-tests.py --user-session
python3 scripts/verify-tests.py -c release --user-session
```

This builds testable bundles, stages owned copies and fixture scripts in a temporary project outside Documents, and launches a local verification app without touching the installed Lookout copy or its preferences. It uses the toolchain's [documented Swift Testing helper](https://github.com/swiftlang/swift-testing/blob/main/Documentation/CommandlineDebugging.md), verifies completion, retains logs, and removes the completed temporary host. It does not weaken native ancestor checks. Use the terminal host for the opt-in compositor test; the user-session wrapper is for the regular suites.

Collection-helper safety tests also cover timeout, cancellation, output overflow, a helper ignoring SIGTERM, exit before cleanup, spent-handle rejection, sibling isolation, fallback reaping, concurrent short-lived commands, invalid commands, and embedded NUL rejection. Helpers are spawned through exclusive native child handles and only the owning worker may signal or reap them. The tests never use a cached PID for fallback termination.

## Browser session discovery

Lookout currently supports the agent-browser 0.39.4 sidecar format. A session row identifies the daemon that owns its local Unix socket, verified against the snapshot's user, start identity, boot, executable, and kernel peer generation. It does not claim that a browser is running or assign its helpers to that session. Browser/session stop remains unavailable.

The default location is `~/.agent-browser`, including `namespaces/<namespace>/run`. If Lookout inherits an absolute `AGENT_BROWSER_SOCKET_DIR`, that base takes precedence; an inherited absolute `XDG_RUNTIME_DIR` supplies `<runtime>/agent-browser` otherwise. Finder launches normally use the home location. A custom path in another process's environment is not automatically discovered. No new folders or files are created by discovery.

For the optional live fixture, install agent-browser 0.39.4 and compile the tests first:

```sh
swift test
python3 scripts/check-browser-sessions.py
swift test -c release
python3 scripts/check-browser-sessions.py --configuration release
```

The runner uses an empty config, a temporary socket base, its own namespace, and two blank-page sessions. It requires a completed Swift integration result, checks that regular sidecar bytes remain unchanged, verifies that both browsers still respond, then closes only those fixtures and waits for daemon exit before cleanup. Browser idle deadlines bound orphan lifetime. It does not use existing profiles or the default session. The standard suite skips this live integration unless the fixture root is provided; it never launches agent-browser itself.

For native review, use disposable sessions in an isolated namespace under the home location so a separately identified Lookout preview can discover them. Search by namespace and session name in Automation, select each daemon, and verify the session card, unavailable helper membership, disabled stopping, and existing project evidence. Keep generic browser/helper rows separate. Repeated refresh must not create an extra browser or change session files. After a fixture exits, its live label must disappear from the outline; selected details may retain the last observed label with the exit notice. Check both appearances and keyboard search.

Regular tests cover root/namespace metadata, stale and unsupported records, malformed labels and credential-like payloads, owner/identity/executable checks, symlinks, hard links, FIFOs, writable metadata, changed records, duplicate claims, scan limits, cancellation, namespace priority over a busy cache folder, and native peer checks that send no protocol bytes. Projection and diagnostics tests cover session search, removal of lost evidence, resource counting, and exclusion of private labels from diagnostic exports. Unsupported records stay generic, and unavailable/limited discovery is separate from a failed process snapshot.

The workflow in `.github/workflows/verify.yml` selects the macOS 26 Apple silicon runner and Xcode 26.6. It runs both build configurations through the completion-checked runner, tests that runner's report checks, runs the workspace check, and invokes `build-dmg.sh`, which builds a fresh app and verifies its signature and DMG. It verifies the checksum before uploading the DMG and checksum as a short-lived testing artifact. The 2026-11-02 hosted run failed during compilation because `@main` was declared in `main.swift`; the entry point is now `LookoutMain.swift`. Local success does not establish a hosted pass of that fix. Login registration is never enabled by the standard tests or CI.

Require a test completion report as well as exit status for opt-in native checks. During build 7 validation, the compositor check exited zero after announcing its start, without reporting completion, both with and without `--skip-build`. The 2026-11-02 follow-up reproduced this intermittently, including a local app host; other terminal/debugger runs completed. The checked runner rejects incomplete results and skipped compositor tests. A reliable compositor host remains an open validation item.

## Directory-rule foundation

The backend loads a version-1 rule document from `~/Library/Application Support/Lookout/project-rules.json` when present. It creates no file on a missing-store read. Rule-management and Shared-assignment controls remain the next interface batch; these checks exercise the backend and app model rather than a completed user flow.

The store accepts at most 256 rules and a 1 MiB document, with absolute canonical folder paths bounded to 4,096 UTF-8 bytes. It rejects duplicate IDs, invalid paths, unsupported versions, symlink/non-regular/hard-linked files, and unexpected file ownership. Writes are atomic and run on the store actor; failed writes leave the previous effective rules in use. A stable `project-rules.json.lock` file provides nonblocking coordination between Lookout writers. Saves compare current file bytes with the last loaded document under that lock; observed external changes require an explicit reload, including when a newer schema arrives after startup. The lock coordinates Lookout instances, not arbitrary external editors. Rules contain folder scope, destination, ID, and source project boundary, without commands or activity history.

`ProjectRuleTests` and `ProjectRuleAppTests` cover relaunch persistence, deletion, corruption, failed saves, limits, canonicalization, path-component boundaries, symlinks, missing folders, nested repositories/worktrees, equal-rank conflicts, temporary overrides, Shared grouping and single counting, source-evidence restoration, and revocation of stop reviews. A paused execution refresh test changes a rule while membership remains unchanged and verifies that no request is sent. Shared activity is excluded from project membership; generic individual eligibility remains separately reviewed.

## Reviewed process stopping

Use only the disposable workspace above for shutdown checks. Select the Alpha server; from the menu-bar popover, choose **Review in window…** to carry the selection into the persistent window without stopping it. Open **Stop process…** there and inspect the PID and executable. The review includes one process only. Press Return or Escape to cancel; Alpha, Beta, and the worker should remain. Reopen the review and explicitly click **Stop process**. The result should report Stopped and retain the selected process details after it disappears. Beta and the worker must remain available. This individual action never stops a whole project, browser session, or process tree.

For a target that ignores ordinary termination, the result must say Still running and offer **Force Quit…** through a second review. There is no automatic escalation. Force requires fresh native validation of the same reviewed generation and remains unavailable after an inspection failure or changed identity. A review expires after 60 seconds. A successful signal alone is not a stopped result; failed inspection reports an unavailable outcome.

Native tests exercise disposable listeners, sibling isolation, ignored SIGTERM, separate Force Quit, stale lifetime/boot/owner/executable data, an exec in the same PID, and kernel rejection of an incorrect process generation. Controller and app-model tests cover review cancellation, expiry, duplicate requests, preparation without signals, observation failures, and retained outcomes. These establish local behavior on the test Mac; earlier macOS, Intel, Developer ID distribution, full VoiceOver, and the complete reference workload remain separate checks.

## Reviewed project stopping

Use disposable projects only. Choose the stop-circle control beside a project name (accessible label **Stop project <name>…**). From the popover, this opens the persistent window and review. The sheet lists all observed project activity, including activity hidden by search or filters, with eligible targets and exclusion reasons. Browser activities, databases, conflicting assignments, unsupported/protected runtimes, and targets with another active individual review are excluded. Parent/child relationships do not add targets. The shared controller retains at most 256 reviews; additional targets show an unavailable reason rather than being silently omitted.

1. Review Alpha's project. Verify its server and worker appear even when search matches only the server, while Beta's processes are absent. Return and Escape cancel; neither process should exit. Reopen to verify cancellation released the reviews.
2. Confirm **Stop N processes**. Requests run concurrently and show per-target outcomes plus a summary. Alpha's eligible server/worker should exit; Beta must remain available. Both UI hosts must prevent another action until this review/result is closed.
3. Change project membership after reviewing (start/exit an activity or change its assignment), then confirm. A fresh scan must reject the old scope without signalling any target. Close and review again. Collection failure likewise prevents execution. Changed native identity is independently rejected by the process controller.
4. Use a disposable runtime that ignores SIGTERM. Verify Still running, then choose **Force Quit remaining…**. This opens a second review listing only original survivors. Cancel sends no further signal. Explicit Force Quit revalidates membership and native identity; new processes are never added. Closing results releases retained Force Quit reviews.
5. Review both appearances, long project names, many targets, keyboard cancellation, excluded-only projects, disabled controls during scans, window/popover handoff, and VoiceOver labels. Keep pointer/focus and accessibility checks separate from automated coverage.

`ProjectStopTests` covers full-snapshot scope with twenty eligible processes, exclusions and project isolation, duplicates, cancellation, cross-host action ownership, scope/identity/owner/executable/classification changes, failed scans, expired reviews, partial results, separate Force Quit, and original-survivor isolation. Its native macOS test stops two disposable listeners from one project and verifies a second project's listener remains running. These tests do not stop existing user activity. Native action tests require an execution context whose ancestor metadata is readable. A root-owned login/supervisor can make a terminal-launched test host fail closed with inspection unavailable; this is not permission to bypass the ancestor check. Validate those tests in a normal user app launch context.

On 2026-11-02, an isolated release preview passed the native project-row review, Return-to-cancel, search-hidden worker inclusion, two-process Alpha shutdown, retained results, and Beta HTTP isolation checks. The full debug suites passed in an isolated user app launch context (63 core tests and 33 app tests, with opt-in integration checks skipped). The release bundle passed strict signature verification. Broader appearance and VoiceOver checks above remain manual release work.

## Performance endurance and window coverage

```sh
python3 scripts/endurance-check.py --seconds 1800
python3 scripts/verify-tests.py --native-visibility
```

The endurance script runs an optimized, opt-in test with the real collector and two native SwiftUI hosts. It alternates simulated foreground/background visibility every minute, rotates a temporary project server and worker every five seconds, and records aggregate memory, file-descriptor counts, scan counts, and CPU including collection helpers. The server binds ephemeral loopback TCP and UDP ports. Only owned fixtures and test processes are stopped; temporary projects are removed on exit. Existing Lookout and development processes remain running.

Results are saved under ignored `.build/performance-followup/endurance/`: `samples.jsonl`, `summary.json`, `tests.log`, and `cleanup.json`. Use `--output` for a separate run, or `--seconds 60` for a smoke check. Builds use an isolated `.build/endurance-check` directory so development builds can continue; `--scratch-path` overrides it. Reports contain aggregate counts and the test host PID, without monitored commands or paths. Checks reject scan errors observed at sampling, growing identity/disclosure state, missing fixture discovery, excessive memory growth after warmup, and descriptor growth. The memory limit is a generous regression tripwire, not proof that every allocation is reclaimed; use heap tools and compare the sample trend as well.

The native hosts remain offscreen, so this measures the model and native view lifecycle with simulated visibility, not interactive scrolling or the shipping app's complete foreground CPU. The separate compositor check briefly shows two small windows to verify real coverage, reveal, and close transitions. Both opt-in tests are skipped by the ordinary test suite. Neither check establishes earlier macOS/Intel compatibility or sleep/wake behavior.
