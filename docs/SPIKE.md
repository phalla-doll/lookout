# Lookout technical spike

Date: 2026-10-30  
Status: Local targeted-stop testing preview implemented; release validation incomplete
Chosen layout: 01 — Project outline

## Environment and architecture decisions

The baseline runs as the ordinary user (effective UID 502), without a root helper or additional privacy permission requests, on Apple silicon running macOS 27.2 (26B123). Builds use Xcode 27.0 and Swift 6.4 in Swift 6 language mode. macOS 14 is the candidate minimum deployment target; it is not yet a verified minimum supported release. Intel and older macOS runtime coverage remain unverified.

The implementation is a Swift package with a SwiftUI presentation target and an AppKit `NSStatusItem`/`NSPopover` host plus a persistent `NSWindow`. Both hosts share the same model and layout. The explicit host controls visibility, available height, and monitoring cadence. A separate core target contains collection, classification, attribution, socket parsing, and redaction. A small C target contains the `libproc` and `sysctl` boundary.

The original spike established enough local coverage to proceed with the read-only prototype in testing alpha **0.1.0 (5)**. The subsequent build 6 checks below cover narrowly scoped process controls, not general release readiness. The [hands-on testing guide](TESTING.md) covers the current preview and its disposable test workspace.

## Coverage

| Area | Result | Evidence and limits |
| --- | --- | --- |
| Process enumeration | Limited | Live scans see roughly 1,050–1,100 process entries. Entries with unavailable metadata remain visible through All processes. `libproc` enumeration failure becomes an explicit collection error; there is no `ps` fallback yet. |
| Process identity | Limited | About 700–750 entries expose PID plus microsecond start time and boot identity. Repeated reads of the current process remain stable; tests distinguish reused PIDs with different starts. Unverified identities never receive socket joins. Real PID reuse under churn remains unverified. |
| Owner, executable, working directory | Limited | Available for ordinary-user fixture processes and many other processes. Other users and protected processes have missing fields. Working directories are never inferred from runtime installation paths. |
| Arguments and redaction | Pass for tested formats | Structured `KERN_PROCARGS2` arguments are parsed without returning environment entries. Raw buffers are transient. Tests cover named credentials, environment assignments, URLs, headers, curl aliases, recognized wrappers, malformed data, and unsupported inline code. A live fixture's synthetic secrets are absent from its command and encoded snapshot. Unknown positional credential formats remain outside the guarantee. |
| TCP and UDP | Pass locally | System `lsof` 4.91 supports NUL field output. Disposable fixtures verify TCP listeners and UDP local bindings. Parser tests cover IPv4/IPv6, shared port numbers, duplicates, connected UDP local endpoints, and exclusion of established TCP connections. |
| Socket/process joins | Limited | Process identity is sampled before socket discovery and checked again afterward. Only unchanged, verified identities receive sockets. Integration tests cover ordinary fixture exit. Forced PID-reuse churn remains unverified. |
| Project attribution | Pass for tested rules | Accessible cwd resolves repository/worktree roots, including `.git` files, or a nearest recognized project manifest. Direct evidence beats inherited ownership. Resolver tests keep equal-ranked conflicts Unassigned and retain conflicting evidence after a manual override. Production direct evidence currently comes from cwd; integration/session evidence is a future adapter. |
| Workers and automation | Limited | A Python worker without a listener remains relevant. Common runtime and headless-browser classification exists. Verified agent-browser session discovery, helper grouping, and session-specific shutdown are not implemented. |
| Failure behavior | Pass for tested paths | Tests exercise helper timeout/output limits, suppression of duplicate refresh, refresh on reopening an old cached snapshot, and preservation of the last successful snapshot after failure. UI scan scheduling waits until the preceding scan completes and backs off after errors. Slow filesystems and sleep/wake behavior still need manual exercises. |
| Native views | Limited | Offscreen renders of the actual SwiftUI/AppKit views were inspected in light/dark appearances, details, preferences, and no-results state. The alpha adds a persistent native window. Native UI checks verify search by project/port, detail navigation, redacted command display, Cmd-K, Preferences, and retained details after a fixture exits. An Escape focus issue found during this review was corrected and verified for returning from Preferences and clearing search. Full VoiceOver, focus preservation across all scans, and real menu-bar geometry remain manual checks. |
| Local signing | Limited | Debug and release app bundles build and pass strict local code-signature verification with ad-hoc hardened-runtime signing. The signed debug executable collects real data during native rendering. A fresh Finder-launched permission matrix, Developer ID signing, notarization, and other OS releases remain unverified. |

## Collection commands and availability behavior

Socket collection uses the installed system tool with structured arguments:

```sh
/usr/sbin/lsof -nP -iTCP -sTCP:LISTEN -iUDP -F0pftPnT
```

TCP and UDP share one invocation to amortize kernel enumeration. Socket identity retains transport, address family, local address, and port. Connected UDP sockets expose the local binding; established TCP connections do not count as listeners. Duplicate descriptors for the same binding are deduplicated per process.

Exit status 1 represents no matches only when both stdout and stderr are empty. Diagnostics with successful output produce a sanitized partial-coverage warning. Other failures retain the previous complete snapshot. Tool output is capped at 4 MiB and a four-second execution timeout. No raw tool diagnostics are published or logged.

The C compatibility boundary can explicitly lose fields or fail a scan if macOS changes its private process interfaces. This is an intentional degradation path, not a claim of long-term API stability. [Apple's engineering guidance](https://developer.apple.com/forums/thread/837541) explains the compatibility risk.

## Performance

These measurements come from the development Mac under its live workload, not the full acceptance workload. It has roughly 1,000 visible processes but only about 20 visible sockets and six attributed project folders, below the planned 100-socket/20-project reference. CPU includes the inspector and its collection subprocesses and is expressed as a percentage of one core. Resident memory is sampled at completed scans, so transient peaks may be missed.

The initial release-mode collector used separate TCP and UDP invocations at a 15-second idle interval. Across 611.6 seconds and 39 samples it averaged **1.70% of one CPU core**, above the 1% target. The first useful snapshot took 0.29 seconds, the mean scan 0.38 seconds, and the maximum 0.91 seconds. Sampled collector resident memory reached 13.6 MiB.

The implementation now combines both transports in one invocation. The prototype defaults to **3 seconds while open and 30 seconds while closed**, with 15 seconds still available as an explicit preference. Native freshness timers run only while the activity window or popover is visible. The repeated release-mode run lasted **611.3 seconds across 20 samples** and averaged **0.72% of one CPU core**. Its first/maximum scan took **2.60 seconds**, mean scan **0.40 seconds**, and sampled collector resident memory peaked at **14.2 MiB**. The final sample contained 1,072 process entries, 727 verified identities/accessible working directories, 19 visible sockets, and six attributed project folders. This passes the collector CPU target on this workload; it does not establish full-app background CPU or performance at the complete reference workload.

Native debug rendering with live snapshots used approximately 112–124 MiB of resident memory, including the native window and bitmap capture. This is a short rendering measurement, not a ten-minute full-app background benchmark. Popover-open latency, complete application CPU with the popover closed, slow mounts, and sleep/wake recovery remain unverified.

## Reproduction

Run from the repository root:

```sh
swift test
./scripts/build-app.sh debug
./scripts/build-app.sh release
swift run -c release lookout-inspect --benchmark 600 --interval 30
```

The tests launch only their own disposable Python fixtures and bounded command helpers, and terminate those fixtures on completion. TCP fixtures bind ephemeral loopback ports; UDP uses a separate ephemeral port. No existing development server or browser session is terminated. Temporary fixtures and captures are not committed.

To reproduce native view captures, first build the debug bundle, then run:

```sh
mkdir -p .build/ui-captures
./build/Lookout.app/Contents/MacOS/Lookout --capture "$PWD/.build/ui-captures/outline.png"
./build/Lookout.app/Contents/MacOS/Lookout --capture "$PWD/.build/ui-captures/dark.png" --dark
./build/Lookout.app/Contents/MacOS/Lookout --capture "$PWD/.build/ui-captures/details.png" --detail
./build/Lookout.app/Contents/MacOS/Lookout --capture "$PWD/.build/ui-captures/test-details.png" --detail --query "Lookout Test"
./build/Lookout.app/Contents/MacOS/Lookout --capture "$PWD/.build/ui-captures/solid-tabs.png" --dark --opaque-controls
./build/Lookout.app/Contents/MacOS/Lookout --capture "$PWD/.build/ui-captures/no-results.png" --query absent-test-query
./build/Lookout.app/Contents/MacOS/Lookout --capture "$PWD/.build/ui-captures/preferences.png" --preferences
```

Capture mode exists only in debug builds, renders the actual native view offscreen, writes the requested PNG, prints aggregate coverage, and quits. Start the [disposable workspace](TESTING.md#create-disposable-activity) before using the `Lookout Test` query; `--detail` selects the first visible activity with sockets after filtering. `--opaque-controls` previews the tab fallback without changing system settings. Captures can contain local project names and paths; they remain under ignored `.build/` and are not uploaded. The window-server glass layer is absent from offscreen captures. These renders do not replace live glass, interactive accessibility, or menu-bar testing.

## Before enabling broader controls

Before enabling browser/session controls, implement and verify the agent-browser adapter's discovery and shutdown contract against disposable named sessions. Prove session identity and helper membership, unchanged session count during discovery, isolation between two sessions, ownership checks, PID-reuse rejection, and post-action outcomes. Extend and verify protected-target rules before expanding the supported executable list. Browser/session and project-wide controls stay disabled until their scope checks pass; they are not enabled by the single-process checks below.

History, saved mappings, explicit Shared assignments, login-item preferences, performance across the full reference workload, accessibility, and distribution checks follow in the remaining milestones.

### Owned-helper safety foundation (2026-10-31)

Collection helpers now use `posix_spawn` and an exclusive child handle rather than Foundation's automatic reaping. One worker serializes all `waitpid` and signal operations. Until that worker collects a terminal exit, the child retains its PID; after collection, the handle rejects further signals. Exit notifications only wake the worker and never reap or signal. Auto-reaping SIGCHLD configurations are rejected, unrelated file descriptors are closed on spawn, and stdin is `/dev/null`. A wait failure disables further signalling. This relies on the application preserving exclusive reaping ownership; no generic `waitpid(-1)` reaper may be added. See Apple's [spawn](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/posix_spawn.2.html) and [wait](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/waitpid.2.html) interfaces.

Timeout, cancellation, and output overflow still request SIGTERM, allow a short grace period, and escalate only for the owned helper. Tests no longer send fallback signals through a cached PID. Eight added tests cover spent handles, exit before signalling, unexpected reaping, unsupported signals, sibling isolation, final cleanup, concurrent short-lived commands, invalid commands, and output overflow. The full ordinary suite passes with two native opt-in checks skipped; a live collector scan also succeeds. These are local checks, not a supported-OS or PID-reuse stress certification.

This owned-helper mechanism cannot stop an arbitrary monitored process. At this checkpoint user-facing Stop remained disabled. The next milestone below adds a separate monitored-process mechanism; browser/session and project-wide actions still require their dedicated scope validation.

### Reviewed single-process controls (2026-10-31, build 6)

`StopTarget.c` isolates the private `PROC_PIDT_BSDINFOWITHUNIQID` layout and obtains start time, lifetime identifier, owner fields, and execution generation in one read. It pins the executable through `proc_pidpath_audittoken`. Before every request it rechecks identity, boot, ownership, flags, executable, and self/ancestor exclusion. Signal delivery uses the dynamically resolved `proc_signal_with_audittoken`; there is no PID-only fallback. XNU's [process identity lookup](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_proc.c) validates the generation, and its [signal path](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/proc_info.c) checks caller permissions. The [metadata ABI](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/proc_info_private.h) remains a compatibility boundary: short reads, missing fields, absent symbols, or failed validation deny the action.

The current allowlist covers Node, Bun, Deno, Python, Ruby, PHP, and uvicorn executable names, excluding protected system paths, privilege-changing/traced/system flags, other owners, root/elevated operation, Lookout itself, and its ancestors. Browser and database activities are excluded in the controller. This allowlist restricts scope; it does not infer that a runtime is unnecessary. A review authorizes one pinned generation only, with no helper, descendant, shared dependency, session, or replacement selection.

One shared controller serializes requests per identity, limits retained reviews, expires reviews after 60 seconds, and observes the original target after signalling. Only an ordinary request followed by a confirmed still-running observation enables a separate Force Quit request. Failed inspection reports Outcome unavailable; changed identity never authorizes a replacement or claims a supervisor restart. The popover and window share pending/result state. Confirmations are hosted in the persistent activity window; the popover's Review in window action transfers the selection without signalling. Both confirmation sheets default Return to Cancel and support Escape; destructive actions have no default keyboard shortcut.

Local automated checks cover stale boot/start/owner/executable values, self/ancestor/system-executable protections, kernel rejection of an incorrect generation, exec within the same PID, listener closure, sibling isolation, ignored SIGTERM, explicit Force Quit, cancellation, review expiry, observation failures, and duplicate requests. The signed optimized app was also tested through its native UI with an isolated bundle identifier: Return/Escape cancelled ordinary review; explicit Stop closed only Alpha's listener while Beta and the worker survived; a resistant worker remained alive after ordinary stop, Return cancelled its Force Quit sheet, and explicit Force Quit produced a verified Stopped result. Only owned disposable fixtures were stopped, and the preview and fixture workspace were closed afterward.

Result: Pass for these local individual-process scenarios on the development Mac. Earlier macOS/Intel, Developer ID/notarization, full VoiceOver, all process-reuse stress cases, complete performance acceptance, browser/session shutdown, project shutdown, and reliable supervisor restart attribution remain unverified or unimplemented. Generation rejection is demonstrated with an incorrect token and an actual exec; this is not a claim of exhaustive real PID-wrap stress testing.

## Local testing alpha

The alpha adds a persistent window for reviewing live activity while switching apps, first-launch visibility, Finder reopen, and visibility-aware polling across the window and popover. Closing or minimizing the window uses the closed cadence; closing it returns the app to the menu bar. A monitoring guard prevents a late scan completion from rearming polling after monitoring has stopped.

Diagnostics copy only allowlisted system/build information and aggregate availability/timing/counts. A sentinel test verifies that process names, commands, paths, association evidence, warning text, and provider error strings are absent.

The disposable workspace starts two loopback HTTP servers in different temporary projects and a worker with no sockets. It provides isolated fixture exit commands and bounded cleanup. Integration tests validate project attribution, TCP binding discovery, search matching by project/port, redaction, and the exit of only Alpha while Beta and the worker remain. During native review, Alpha changed to **No longer observed** after its disposable process exited; Beta continued to return HTTP 200 after Lookout quit. At this alpha milestone, the automated suite had **21 tests**, including parameterized credential cases.

This is suitable for local read-only feedback. Browser adapters, process controls, history, notarized distribution, and complete release acceptance remain outstanding.

## Filter tab refinement

Build 3 replaces the dense rectangular picker with a 40-point capsule containing equal-width, 32-point tab targets and 13-point labels. The selected pill uses SwiftUI's public `glassEffect` API on macOS 26+, following [Apple's guidance for custom Liquid Glass views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views). The track uses a standard material, avoiding nested glass surfaces. The search field shares the capsule shape.

Native window checks on the development Mac confirmed the light and dark glass appearance, pointer selection for all three filters, Command-1/2/3, Left/Right navigation with a focused tab, and the selected accessibility trait. The accent-colored focus outline was removed following review; the glass pill remains the selection indicator. Reduced motion disables selection animation. Reduced transparency, increased contrast, and pre-macOS-26 systems use an outlined solid selection; the debug opaque override was rendered to inspect that fallback without changing system settings. Full VoiceOver and earlier-system runtime acceptance remain open.

Window-server glass effects do not appear in `cacheDisplay` offscreen images. Use the live native window to review the glass; offscreen captures remain useful for content layout and solid fallbacks.

## Activity detail refinement

Build 4 brings memory, CPU, and runtime into a summary strip, followed by port bindings, project association, and the redacted command. Secondary identity fields, executable, and working directory remain available in an expandable **Process details** section. Long values wrap and remain selectable. Subtle rounded content surfaces and capsule actions match the filter refinement; Liquid Glass is reserved for the back navigation control. No accent-colored focus outline is added.

Native review with the disposable workspace checked light and dark appearances, long command/path wrapping, process disclosure, redacted copy feedback and paste contents, the worker's no-port state, and its observed exit. The rounded service menu retains HTTP and HTTPS options. After exit, the notice and last details remain, temporary assignment is hidden, and final runtime is shown as unavailable instead of continuing to increase. Light and dark offscreen captures also checked content layout; native glass appearance requires a live window. The existing 21 tests pass. Full VoiceOver, increased-contrast system behavior, and earlier macOS runtime verification remain separate acceptance checks.

Build 5 applies the SF Rounded system design to all explicit interface fonts and the root font environment, including outline, filters, details, commands/paths, and Preferences. Numeric measurements and ports retain monospaced digits. Icons use SF Symbols through `Image(systemName:)`, `Label(systemImage:)`, and the AppKit system-symbol initializer for the menu-bar item. The search shortcut now uses the `command` symbol. No bundled font or icon dependency is required.

## Performance hardening (2026-10-30)

The performance review follow-up changes command basename checks to lexical path operations and evaluates inline-code suffix flags in one reverse pass. It retains structured URL credential redaction and conservative handling of shell/inline-code commands. An optimized harness using the same 767 observed argument lists measured 108.7 ms for the previous redactor and 31.8 ms for the new one, averaged over five passes, with no output differences. The new regression coverage also exercises wrapper paths, suffix ordering, and a 16,000-argument input.

The model now caches assignment-adjusted activities, stable ordering, visible groups, resource totals, and flattened outline entries. Snapshot or assignment changes rebuild the base projection; query/filter changes rebuild the visible projection; disclosure changes rebuild only outline entries. On the same snapshot, repeated All processes outline reads fell from 7–11 ms to below 0.01 ms in an optimized model harness. Changing its search query still took approximately 3–4 ms. These measurements exclude SwiftUI layout and rendering.

Each header, ownership notice, and activity is an individually identified child of the lazy stack. A native offscreen check with an expanded group of 1,000 synthetic activities evaluated only eight activity row bodies for the initial viewport. Native captures checked both a real project outline and the large synthetic group. Interactive scroll smoothness and accessibility acceptance remain separate checks.

The collector retains up to 512 working-directory lookup results, including negative results, for 30 seconds without extending expiry on cache hits. Repository marker and symlink changes are re-evaluated after expiry on the next scan; changes to a process's working directory use a new lookup key immediately. Process identity rechecks remain uncached and use a small libproc read rather than repeating executable, directory, and resource inspection. Permission-limited processes retain an unavailable start identity and are never assigned sockets without verification.

Collection helpers now wait on stdout/stderr readiness and an explicit child-exit/cancellation notification, replacing the 5 ms read/sleep loop. Timeout, output-limit failure, and cancellation terminate the owned helper, allow a short termination grace period, escalate if necessary, and wait for exit. These cleanup paths apply only to helpers created by the runner; monitored activities remain read-only.

A fresh optimized baseline was compiled from the pre-change Git sources, and the final release inspector was rebuilt using SwiftPM's reported product directory. Both were measured on this Mac with the visible interval of three seconds and `--benchmark 30 --interval 3`:

| Collector measurement | Before | After |
| --- | ---: | ---: |
| Samples / elapsed time | 10 / 31.9 s | 11 / 32.9 s |
| Visible processes | 1,056 | 1,016 |
| Visible sockets / project groups | 26 / 6 | 20 / 6 |
| Mean scan | 348 ms | 157 ms |
| Maximum scan | 355 ms | 179 ms |
| CPU, percent of one core including helpers | 8.70% | 5.24% |
| Sampled peak collector resident memory | 13.4 MiB | 14.0 MiB |

This is a short comparison on a changing live workload, below the 100-socket/20-project reference. It does not establish the ten-minute full-app background CPU target or transient memory peaks. A debug native capture sampled approximately 114 MiB of app resident memory including its offscreen rendering work.

All 32 tests pass in both debug and release. New tests cover helper escalation/reaping, cancellation, simultaneous pipe draining, child exit after closing its pipes, bounded lookup caching and expiry, identity-only checks, stable ordering, filters/search, assignments, PID reuse, stale snapshot retention, and large-group disclosure/row identities. Existing credential, socket, and disposable workspace integration tests continue to pass.

## Visibility and retention follow-up (2026-10-30)

Polling now follows actual window occlusion. Either a partially visible activity window or popover keeps the visible cadence; fully covered, hidden, minimized, and closed surfaces use the background cadence. Repeated occlusion notifications with no visibility change do not reschedule monitoring. An opt-in native compositor check passed for coverage, reveal, and closing; it pumps AppKit events explicitly because the test host does not run `NSApplication.run()`.

Background scans still update the snapshot, resource totals, process identities, ordering, and selected-process availability, but defer the visible groups and outline projection. Revealing the interface rebuilds from the latest cached snapshot before requesting any due scan. Search, filters, selected details, and disclosure for observed projects survive. Disclosure entries for projects absent from the complete successful snapshot are removed, independent of search/filter results.

First-seen history is now committed only with a successful snapshot, so repeated socket failures cannot accumulate newly observed identities. Classification and display naming share one transient normalized argument string and use lexical executable basenames. Raw arguments and normalized command text are not cached between scans; redaction and identity verification remain independent.

An optimized model harness measured 200 refreshes of the same 1,000 synthetic activities in 20 groups. Hidden refresh preparation fell from **1.68 ms to 0.68 ms**, about **60%**, while visible refresh preparation was approximately **1.54 ms before / 1.57 ms after**. This isolates model work and excludes collection, SwiftUI layout, and drawing. A short live collector comparison at three-second intervals showed no material change: **4.76% before / 4.73% after** of one core, and **145 ms before / 146 ms after** mean scan time, across 11 scans per run. Live process counts changed from 944 to 952, and the later run included endurance fixtures. These short runs do not support a claim of reduced total collection CPU.

The 36 regular tests pass in debug and release; the native compositor and endurance tests are opt-in and skipped by the normal suite. Added regressions cover classification labels, failed-scan history retention, hidden snapshots and failures, immediate projection on reveal, project disclosure cleanup, and combinations of covered/minimized/absent/visible hosts. Signed debug and release bundles pass strict local signature verification. Native outline, updated Preferences, and dark details captures were inspected for layout regressions.

The reproducible endurance runner and its limits are documented in [Testing Lookout](TESTING.md#performance-endurance-and-window-coverage). It uses isolated builds, bounds its own test and fixture lifetimes, samples memory and descriptors, and cleans up only its owned subprocesses and temporary projects. Native host visibility is simulated in that run; real occlusion is checked separately.

A separate signed optimized app bundle was run for **600.2 seconds** with the interface unopened and the default 30-second background interval. It used an isolated bundle identifier and left the installed app running. External `proc_pid_rusage` sampling converted CPU counters with this Mac's Mach timebase and included reaped collection children. CPU averaged **0.56% of one core**, including startup. Across 61 samples, resident memory peaked at **87.4 MiB** and ended at **78.7 MiB**; final physical footprint was **19.4 MiB**. The test app was terminated and its isolated preferences removed afterward. This passes the ten-minute full-app background CPU target on the current workload of roughly 1,000 visible processes, with fewer sockets and project groups than the complete reference workload. It does not measure memory after opening the shipping interface or establish the full reference-workload target.

The native-host endurance run completed **1,800.1 seconds** with **307 scans** (280 foreground / 27 background), **350 project rotations**, and **700 owned fixture processes** created and reaped. It recorded **zero sampled scan errors** and **zero descriptor growth after warmup**. Descriptor samples were normally 13, with a transient peak of 17 while collection pipes were open. Sampled resident memory peaked at **142.3 MiB** and ended around **141.1 MiB**; the mean of the last six samples was **4.3 MiB** above the first six samples after warmup. Memory remained near 139–142 MiB through the later phases. Three live heap checks, including one near 27 minutes, reported **zero leaks** with full inspection available for the test host. Cleanup confirmed the owned test and final fixtures exited, and temporary projects were removed. A separate 60-second smoke run of the final isolated-build runner also passed and cleaned up.

The endurance host averaged **4.14% of one core**, including helpers, while alternating its two native hosts between simulated visibility states. This includes Swift Testing and native host work and must not be compared directly with the shipping app's background-only CPU figure. These results show no sustained retention problem under this process-churn workload; they do not rule out leaks in untested interactive paths, sleep/wake behavior, or other platforms. Aggregate reports and heap checks are retained locally under ignored `.build/performance-followup/`.
