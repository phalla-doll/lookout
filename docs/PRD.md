# Lookout Product Requirements

Status: Local preview includes reviewed individual-runtime and project-batch stop controls; directory-rule persistence and Shared model foundation implemented; rule management, selected targets, session controls, history, and release validation pending
Created: 2026-10-30  
Platform: macOS  
Interface: Native SwiftUI with AppKit integration where needed

Current source implementation: **0.1.0 (8)**, a local testing preview with real monitoring, a persistent activity window, Liquid Glass filter tabs, refined activity details, SF Rounded typography, SF Symbols, reviewed stopping of individual supported development runtimes and project process batches, optional launch at login, and read-only agent-browser session daemon discovery. The published download remains build 6. [Testing Lookout](TESTING.md) describes what is available now. Session shutdown and complete project shutdown including managed services, verified browser/helper membership, history, saved rules, and remaining login/release validation below remain release work.

Lookout is a macOS menu-bar app for developers who run multiple projects, local servers, terminal sessions, and browser automations at the same time. It shows what is running, which ports it owns, where it came from, and how to stop it.

The menu-bar popover is the primary product surface. Its visual design must feel at home on macOS: calm, precise, compact, and easy to scan. Users should be able to answer routine questions without opening Terminal or a separate dashboard window.

## Problem

Background activity becomes hard to track when projects and agent threads launch independent servers, workers, browser instances, and MCP servers. Generic process names such as Node or Chromium do not explain their purpose. Some activity owns a listening port; other activity runs without one.

The motivating incident involved two headless Chrome for Testing instances started by agent-browser. Both exposed Chromium search icons in the menu bar, while their actual browser sessions were invisible. Identifying and closing them required inspecting process arguments and automation session metadata.

Lookout should make that investigation understandable and repeatable from the menu bar.

## Product goals

1. Reveal relevant development and automation activity across projects.
2. Connect ports and background processes to project folders and named sessions when evidence is available.
3. Make the source and confidence of each association visible.
4. Provide clear controls to open a service, inspect a process, or stop selected activity.
5. Keep the interface polished and the monitor lightweight enough to leave running.

## Primary user

A developer working on several local repositories while using multiple terminals and coding-agent threads. They need to switch context, find which project owns a port, identify forgotten browser sessions, and reclaim resources without disrupting unrelated work.

## User stories

| Situation | Desired outcome |
| --- | --- |
| Several projects have local servers | Find a project, see its ports, and open the appropriate service. |
| A port is already occupied | Search for the port and inspect its owning process. |
| An unexplained browser or worker is running | Identify its executable, session, project association, and observed parent. |
| A project has several child processes | See an organized group and a resource total without duplicate counting. |
| Work on a project is finished | Select the relevant activities, review their scope, and stop them. |
| A background process has no port | See it alongside other development activity. |
| Ownership cannot be determined | See it under Unassigned and attach a project label manually. |

## Product surface

### Menu bar

Lookout has one monochrome status icon that remains legible in light and dark menu bars. When the activity window is closed, clicking the icon opens the popover; clicking again or outside dismisses it. When the window is visible or minimized, clicking the icon brings it forward. Monitoring continues while the interface is closed. Closing either host does not quit the app.

The default menu-bar presentation is the icon alone. A count can be an optional preference after the basic experience is proven. Quit Lookout is an explicit action and stops only Lookout's monitoring.

### Main popover

The popover contains a compact title and refresh state, search, a small set of filters, and a scrollable list grouped by project. Search matches project names, ports, process names, process IDs, and session labels.

Each project row shows its name, running activity count, listening ports, and available resource totals. Expanding it reveals individual servers, workers, and automation sessions. Shared resources and Unassigned activity have their own groups.

The default list prioritizes development and automation activity. A secondary All processes filter can expose other visible processes without filling the primary view with operating-system services. Classification affects presentation; it never authorizes termination.

Selecting an activity opens an inline detail view with a back action. The same outline and details are available in the persistent activity window. First launch opens that window; **Keep window open** and Finder/Dock reopen reveal it again. Both hosts share search, selection, and project expansion state. A separate, larger inspector for lengthy diagnostics remains a later enhancement.

### Activity details

Details include the readable activity name, process identity, executable path, owner, available start time, observed parent relationship, current working directory when accessible, ports, resource use, automation session, and project association evidence.

The current alpha orders details as activity identity and observed status, a memory/CPU/runtime summary, port bindings, project association, and the redacted command. An expandable **Process details** section contains owner, first seen, observed parent, start identity, executable, and working directory. Rounded content surfaces and capsule actions follow the [design brief](DESIGN.md). Commands and paths wrap and remain selectable. After exit, retain last observed details with a notice, hide temporary-assignment controls, and leave final runtime unavailable.

Display unavailable information as Unknown or Unavailable; compact resource summaries may use an em dash with an accessible Unavailable label. Explain permission limitations where they occur. Distinguish process runtime from the time Lookout first observed it.

Commands shown in details must follow the credential-redaction requirements below. Do not collect environment-variable values as a separate data source. A user can copy the redacted command, port, process ID, or project path.

## Release scope

### First release

- Native SwiftUI menu-bar app with a clean macOS appearance.
- Discovery of visible processes and TCP listening sockets, with UDP sockets labeled separately.
- Recognition of common Node, Python, and Ruby development activity, headless browsers, and likely MCP servers when their executable or arguments provide evidence.
- Project grouping using accessible working directories, repository boundaries, observed ancestry, session metadata, and manual assignment.
- An agent-browser adapter for session discovery and session-specific shutdown.
- Available CPU, resident memory, process runtime, executable, and ownership details.
- Open local web service, reveal project in Finder, refresh, search, and selected stop actions.
- A local activity timeline beginning when Lookout is running.
- Optional launch at login, defaulting to off.

### Later releases

- Additional adapters for Playwright, terminal multiplexers, coding-agent sessions, and MCP hosts.
- A launcher or integration that records project and thread identity before work starts.
- Docker and container port mappings, including container-native stop actions.
- Saved views, opt-in notifications, and an optional larger inspector.
- User-defined process classification rules and project aliases.

### Excluded from the first release

- Windows, Linux, remote machines, and cloud infrastructure monitoring.
- Packet capture, firewall control, or security-threat detection.
- Guaranteed attribution of every process to a chat thread.
- Automatically stopping activity based on age, low CPU usage, or missing parents.
- Managing arbitrary system daemons or changing their startup configuration.
- Root helpers, kernel extensions, and Endpoint Security integrations.
- Accounts, cloud sync, telemetry, or an LLM dependency.

## Functional requirements

### Discovery and identity

Use process snapshots and socket inspection to build a consistent view. Ports are one source of activity, not the definition of activity: workers and automation sessions remain visible without listeners.

Treat a process identity as process ID plus start identity within the current boot. Recheck it before any action so a reused process ID cannot cause Lookout to stop a different process. If identity cannot be verified, disable the stop action for that target.

For every socket, retain protocol, address family, bind address, port, and owning process identity. Distinguish TCP listeners from established connections and UDP bindings. Established connections can remain a detail feature; they must not inflate the listening-port count.

Label loopback listeners Local only. Label wildcard listeners All interfaces and specific non-loopback addresses Bound to interface. These labels describe socket bindings and must not claim that a service is reachable from the internet. Multiple sockets may share a port number across protocols, addresses, or address families.

Refresh the process and socket snapshots without overlapping scans. Bound subprocess execution time and retain the last successful snapshot when collection fails, visibly marking it stale. Permission failures must not imply that the machine has no other processes.

### Project and session attribution

Resolve project associations using the strongest available evidence in this order:

1. A manual assignment or saved rule whose scope matches the current activity. A temporary assignment takes precedence over a saved rule.
2. An explicit project mapping recorded by a supported integration and verified against the current process or session identity.
3. Direct evidence: an accessible working directory inside a discovered repository or registered project folder, verified tool-specific session metadata, or a project argument understood by a supported tool parser.
4. A relationship to an observed parent already associated with a project, used only when stronger evidence is unavailable and there is no unresolved conflict.

Validate evidence before applying precedence. Ignore stale session records, mismatched process identities, and arguments whose meaning cannot be established. An arbitrary path in a command is not sufficient project evidence. Direct, verified evidence for project B overrides inherited parent ownership of project A; retain the reason in details.

When equally ranked evidence identifies different projects, keep the activity in Unassigned and show the conflicting sources with an Assign project action. This also applies to overlapping saved rules of equal priority. A higher-ranked assignment can resolve the association, but details must still explain conflicting evidence. Recompute associations when evidence changes and revalidate them before project stop actions; activity with an unresolved conflict is excluded from those actions.

Use repository or worktree roots when available. Preserve worktree paths so concurrent worktrees do not collapse into one indistinguishable project. Do not infer project identity solely from executable location, because shared runtimes serve many projects.

Show manual assignments and verified integration mappings as Explicit, direct evidence as Detected, and inherited parent associations as Inferred, with a short reason in details. Keep ambiguous activity in Unassigned. Processes known to be used by several projects belong in Shared rather than being silently duplicated across totals. Shared requires positive integration evidence or a manual shared assignment; conflicting ownership guesses alone do not establish sharing.

Parent relationships reflect observation, not complete launch history. A detached process may have been reparented before Lookout started. Exact thread identity requires explicit integration metadata or a manual label; a parent-process name is insufficient.

Manual rules must show their matching scope. Avoid persisting a rule based on process ID alone. A temporary assignment lasts for that process identity; a saved rule uses a stable project or session characteristic selected by the user.

### Automation adapters

The first adapter recognizes agent-browser through executable identity, launch arguments, and available session metadata. Group a browser and its helper processes under the corresponding session when identity can be established.

Provide adapter-specific discovery, classification, and shutdown behavior. Validate session names and invoke executables with structured arguments rather than constructing shell commands. Discovery must never start a new browser or create a session.

For unsupported automation tools, provide generic process details and ordinary process termination where permitted. Do not present a guessed graceful-shutdown action.

### Actions

| Action | Required behavior |
| --- | --- |
| Open service | Offer an explicit HTTP or HTTPS action for a selected listener. Translate wildcard binds to loopback for local opening and format IPv6 correctly. Do not assume every port is a website. |
| Reveal project | Open the associated folder in Finder when it exists and is accessible. |
| Copy details | Copy the selected value; commands remain redacted. |
| Stop session | Prefer a supported tool's session-specific shutdown operation. Show the session and affected activity before executing. |
| Stop process | Revalidate ownership and identity, then request termination with SIGTERM. |
| Force quit | Offer SIGKILL separately only after an ordinary stop fails or times out. |
| Stop selected project activity | Present an explicit list of targets and shared dependencies before stopping. Never terminate by broad process-name matching. |

Stop controls must be visually distinct from navigation. A compact review sheet names the targets and explains that unsaved work or an active automation may be interrupted. System processes, other users' processes, and targets that cannot be safely identified have disabled stop actions with a reason. The initial product does not request administrator privileges to work around these limits.

The action boundary must reject PID 0, PID 1, negative PIDs, Lookout itself, and its observed ancestors. Classification, an open port, low CPU, age, and a project assignment never establish that a process is unnecessary or safe to stop. Require current ownership and protected-process checks independently of presentation filters; missing evidence disables the action. Do not treat the collector's system-path display filter as a protection policy.

Bind signalling to the exact reviewed process incarnation through a verified native mechanism. Reading a start time and then calling `kill(pid, signal)` leaves a check-to-signal race and is not sufficient for monitored processes. Revalidate before every request, including Force Quit; if the platform cannot safely bind the action to the reviewed identity, remain read-only for that target. The exclusive unreaped-child handles used for collection helpers apply only to children spawned by Lookout, not to arbitrary monitored processes.

Freeze the reviewed identities and helper list. Scope changes invalidate the review instead of silently adding replacement processes. Serialize actions per identity across the popover and activity window. Cancel is the default action; ordinary stop never automatically escalates to Force Quit. Offer Force Quit only when the same verified identity is confirmed still running after an ordinary stop, with a separate review of possible data loss.

For project actions, evaluate current membership at execution time and show changes that affect the selected scope. Include only verified selected activity and its verified dedicated helpers. Shared databases and unrelated sibling processes are excluded unless selected explicitly. Never assume every descendant of a terminal is part of the same project.

After any stop request, rescan and show Stopped, Still running, Failed, or Restarted. A successful signal or CLI exit alone does not prove the process stopped. If a supervisor launches a replacement, show the new identity and explain the observed restart without repeatedly killing it.

If post-action inspection fails or loses permission, show Outcome unavailable and retain the reviewed context; absence from a partial snapshot is not proof of exit. Confirm exit of the original identity separately from listener disappearance, and do not attribute a new listener or process to a restart from port number or process name alone. No stop request authorizes signalling a replacement identity.

### Credential redaction

Use one sanitization boundary before command or adapter data enters UI state, clipboard exports, history, or diagnostic logs. Keep raw arguments transient within collection and parsing; never persist or log raw commands, environment values, session payloads, or subprocess output. Report collection failures using sanitized messages. Association evidence and event summaries must use sanitized values too.

The initial redaction contract covers these forms, including occurrences inside recognized wrapper commands:

| Form | Required behavior |
| --- | --- |
| Named credential arguments | Redact both `--token=example-secret` and `--token example-secret`. Match names case-insensitively and normalize hyphens and underscores. Initially cover token, access-token, refresh-token, auth-token, api-key, secret, client-secret, password, and passwd. Add tool-specific aliases, including short options, only where their meaning is known. |
| Inline environment assignments | Render assignments such as `API_KEY=example-secret` as `API_KEY=[REDACTED]`, including assignments after an `env` wrapper. Hide the value of every recognized environment assignment, regardless of its variable name. |
| Credential-bearing URLs | Remove URL user information and redact query values with recognized credential names, including `https://user:example-secret@localhost/` and `https://localhost/?token=example-secret`. Hide URL fragments conservatively. Apply this to URLs embedded in option values as well as standalone arguments. |
| Authentication headers | Redact values of recognized Authorization, Proxy-Authorization, X-API-Key, and Cookie headers in supported command formats, including quoted `Authorization: Bearer example-secret` arguments. |

Parse structured argument boundaries when available. Preserve enough non-sensitive command structure to explain the activity, but if truncation, malformed input, or an unsupported nested command prevents safe sanitization, replace the command with Command unavailable rather than displaying or exporting the raw text. Do not claim to detect arbitrary secrets in otherwise unknown positional arguments; extend supported tool parsers when additional credential formats are identified. No show-raw-command action is included in the first release.

Use synthetic sentinel secrets in verification fixtures. Cover separate and equals-style options, case and separator variants, quoted values containing spaces, inline assignments, URL credentials and query values, headers, wrappers, and malformed or truncated input. Assert that fixture secrets are absent from UI state, clipboard output, history after app relaunch, logs, and collection-error messages; also confirm ordinary ports and project paths remain useful.

### History and preferences

Record observed starts, exits, port changes, association changes, and user stop outcomes locally. Observed starts mean First seen when Lookout did not witness the actual launch. Short-lived processes between scans may be missed.

Retain history for seven days by default, with a clear-history control. Persist only redacted, necessary metadata. History survives app relaunch; it does not reconstruct events from before Lookout ran. Manual mappings and preferences persist separately.

Preferences include launch at login, history retention, monitoring cadence, and saved project rules. No notification permission is needed for the first release.

## Visual and interaction requirements

The design should achieve the clarity and finish expected of an Apple utility. Use SF Rounded through the system rounded font design, semantic colors, SF Symbols icons, system materials, and consistent spacing. Keep numeric measurements stable with monospaced digits. The capsule filter selection and back navigation use Liquid Glass on macOS 26+; older-system and accessibility fallbacks remain available. Do not add accent-colored tab focus borders. [Interface design brief](DESIGN.md) defines the visual direction and required states.

Prioritize project names and ports; keep secondary metadata quiet. Show contextual row actions on hover and keyboard focus while keeping them accessible to VoiceOver. Use disclosure for complexity instead of dense cards or permanently expanded technical details.

Support light and dark appearances, increased contrast, Reduce Transparency, Reduce Motion, keyboard navigation, and VoiceOver. Status must remain understandable without color. Keep text and controls legible at supported accessibility text sizes.

## Proposed technical approach

Use SwiftUI for presentation and state. The implemented host uses AppKit `NSStatusItem`, `NSPopover`, and `NSWindow` for menu-bar and persistent-window behavior. A web view or Electron shell is outside the chosen stack.

Separate collection, classification, attribution, actions, local persistence, and UI state. Run collection away from the main thread and publish immutable snapshots so refreshes do not reorder or dismiss the row the user is inspecting.

The alpha uses the system `lsof` tool with field output for TCP/UDP sockets and `libproc` plus `sysctl` for process inspection. There is no `ps` fallback. Unavailable fields remain unavailable, and a failed collection retains the last snapshot with an error. Check the installed tool's supported flags rather than depending on features introduced only in newer upstream releases. Collection stays behind a provider interface so compatibility work does not affect product behavior.

Apple's libproc interfaces can supply useful process metadata, but their compatibility limitations require a focused technical spike and fallbacks. Ship a directly distributed, signed and notarized app as the initial release plan; validate process inspection and termination permissions on the supported macOS versions before locking the release architecture.

Start unprivileged. The core product must not depend on Accessibility, Screen Recording, Full Disk Access, a root daemon, or a system extension. If a data source is unavailable, degrade the relevant feature explicitly rather than prompting for broad access by default.

Use Service Management only for Lookout's optional login item. It does not provide a general interface for controlling other apps' helpers.

## Data model

| Entity | Essential fields |
| --- | --- |
| Process | Identity, owner, parent identity when known, executable, redacted arguments, accessible working directory, start time, first seen, last seen, CPU, resident memory. |
| Socket | Process identity, protocol, address family, bind address, port, state. |
| Project | Stable identifier, display name, canonical folder, optional repository and worktree identity. |
| Session | Adapter, verified session identifier, associated process identities, optional project and thread labels. |
| Association | Subject, project or Shared group, confidence, sanitized evidence and conflicts, assignment source. |
| Activity event | Observation time, event type, relevant identities, redacted summary, action outcome. |

Aggregate each process once per group. Report resident memory as a practical estimate; summing resident memory can count shared pages more than once. Express CPU consistently, including that a process can exceed 100 percent when using multiple cores. Missing measurements remain unavailable rather than becoming zero.

## Performance and reliability targets

These are initial acceptance targets to measure on an Apple silicon development Mac with at least 16 GB of memory, about 1,000 visible processes, 100 visible listening sockets, and 20 project groups. They are not measured results.

- The popover responds within 300 ms using a cached snapshot.
- The first useful snapshot appears within three seconds on the reference setup.
- Refresh approximately every three seconds while an activity window or popover is at least partially visible, and every 30 seconds when all surfaces are fully covered, hidden, minimized, or closed, with backoff when scans are slow. The prototype uses the longer idle interval after the initial 15-second collector exceeded the CPU budget; see [spike measurements](SPIKE.md#performance).
- Observe ordinary changes within two completed refresh cycles.
- Average less than one percent of one CPU core while all app surfaces use the background cadence over a ten-minute benchmark, including collection subprocesses; adjust collection if measurements exceed this budget.
- Target under 150 MB of resident memory during the reference benchmark.
- Refreshes preserve search, expanded groups, keyboard focus, and selected details.
- Sleep, wake, permission failures, and disappearing processes do not crash or freeze the UI.

## Acceptance scenarios

1. Launch servers on two different ports from two repositories. Lookout displays the correct process and project for each, and search finds either by port.
2. Launch a worker without a listener. Lookout shows it when its development identity is detectable, and it is available through the broader process filter otherwise.
3. Launch two named agent-browser sessions. Lookout separates them, groups helpers correctly, and stopping one leaves the other running. Discovery does not launch an extra browser.
4. Stop a server. Lookout verifies its exit and the disappearance of its listener. If a supervisor replaces it, Lookout reports Restarted with the replacement identity.
5. A selected process exits before Stop is clicked, and its process ID is reused. Lookout refuses to signal the replacement.
6. A shared database serves two projects. Stopping activity for one project leaves that database and the other project's processes running unless explicitly selected.
7. A process cannot be inspected fully. Lookout preserves available facts, marks unavailable fields, and does not invent ownership.
8. A process is detached before Lookout starts. The UI does not claim to know its original terminal or chat thread without integration evidence.
9. A listener binds to loopback, a wildcard, and an IPv6 address in separate fixtures. Labels and local-open actions reflect the actual binding.
10. Commands and adapter data contain synthetic secrets in each supported redaction form, plus malformed and truncated variants. Secrets are absent from the UI, clipboard export, persisted history after relaunch, logs, and collection-error messages. Unsafe command text is unavailable, and ordinary non-sensitive details remain useful.
11. The popover works with the keyboard and VoiceOver, in both appearances, and with reduced transparency and motion.
12. Quitting Lookout leaves all monitored activity running.
13. A parent belongs to project A while verified session metadata or a supported project argument identifies project B, with no other direct conflict. Lookout selects B, explains the evidence, and excludes the activity from A's project stop scope.
14. Equally ranked direct sources identify different projects. Lookout keeps the activity in Unassigned, displays both sanitized reasons, and excludes it from project stop actions. A temporary manual assignment resolves it; conflicting saved rules of equal priority remain unresolved. The conflict does not automatically create a Shared association.

Use disposable local fixture processes for action verification. Test process collection, attribution, permission failures, identity reuse, and shutdown outcomes independently before validating the complete menu-bar flow.

## Delivery sequence

The [remaining work and release plan](ROADMAP.md#execution-batches) breaks the unfinished scope into implementation batches, dependencies, and completion criteria. Validate the existing controls, then deliver directory rules, Shared activity, and selected project process controls. Investigate verified browser ownership and incarnation-bound shutdown separately; session rules and project-session controls depend on that contract. Local history and release candidate acceptance follow stable association/action models. CI, installed-login validation, accessibility, compatibility, and distribution preparation run throughout. Unresolved session shutdown requires an explicit release-scope decision before shipping the first release.

Layout 01 (Project outline) is the selected implementation direction. A local testing preview is available with a persistent review window, reviewed stop controls for individual supported development runtimes, and a [hands-on test workspace](TESTING.md). Current validation limits are documented in the [technical spike report](SPIKE.md). Reviewed project process batches are available; browser/session shutdown and complete project shutdown including managed services remain later milestones.

| Milestone | Completion condition |
| --- | --- |
| Technical spike | Record evidence for the implementation gates below, choose the supported macOS versions and UI host, and document usable providers, fallbacks, and measured collection costs. |
| Read-only prototype | Native popover, real process and port data, project grouping, search, details, and all primary empty and error states. |
| Automation and controls | agent-browser sessions, manual associations, verified targeted stop actions, and action-result handling. Enable controls only after identity, attribution-conflict, and disposable-target shutdown checks pass. |
| Release candidate | Local history, preferences, accessibility, performance checks, signed distribution, and acceptance scenarios pass. |

### Technical spike implementation gates

Complete the spike before committing to the full application architecture. Start by selecting candidate minimum and current macOS releases; the development Mac's installed version alone does not establish compatibility. Record results per tested release, user context, tool version, and app build configuration. Use an ordinary non-root user without additional privacy permissions for baseline results.

| Area | Evidence required to proceed |
| --- | --- |
| Process inspection and identity | A field-coverage matrix for identity, ownership, start time, observed parent, executable, arguments, working directory, CPU, and resident memory. Record precision, unavailable fields, permission failures, and process-exit races. Demonstrate the identity checks needed for safe actions; a provider that cannot verify identity supports read-only use only. |
| Socket collection | Actual supported system `lsof` flags and parsed fixtures for TCP listeners, UDP bindings, IPv4, IPv6, duplicate port numbers, and no matches. Demonstrate safe process/socket joins when a process exits or its PID is reused between collection steps. Distinguish empty results from collection failure. |
| Provider compatibility | Identify every `libproc` dependency and its fallback or explicit unavailable state. Exercise provider failure, timeout, and partial-result paths without hanging collection or publishing an apparently complete empty snapshot. |
| Project and session discovery | Demonstrate repository and worktree resolution, direct evidence overriding parent inference, and conflicting evidence remaining Unassigned. Record the supported agent-browser version, metadata source, identity validation, and discovery/shutdown command contracts. Discovery must leave the number of browser sessions unchanged. Validate shutdown only against disposable named sessions and confirm a second session survives. |
| Menu-bar lifecycle | A minimal native host that opens from cached state, dismisses predictably, keeps monitoring while closed, and quits without stopping monitored processes. Exercise search focus, inline navigation, and the stop review with keyboard input to decide between MenuBarExtra and an AppKit host. |
| Collection cost | Benchmark first useful snapshot, scan wall time, collector CPU including subprocesses, and resident memory against the reference workload. Include the ten-minute closed-popover run, open-popover cadence, timeout backoff, and sleep/wake recovery. Document workload differences and tune collection before accepting the proposed cadence. |
| Distribution permissions | Repeat core inspection and disposable-target actions from the intended signed, hardened app configuration without elevated privileges. Record any difference from terminal execution and identify remaining notarization or supported-version checks. |

Store a dated spike report and reproducible fixture instructions in the repository. Each result must be Pass, Limited with documented fallback, or Blocked; untested behavior remains explicitly unverified. Choose the minimum supported macOS release and provider strategy from these results. If a core read-only flow is blocked or collection exceeds the performance budget, revise the approach or scope before starting the full prototype. Keep stop controls disabled wherever identity or target-scope verification is unproven.

## Decisions to resolve during implementation

- Minimum macOS release, based on the user's installed system and required SwiftUI behavior.
- Which process fields remain available without extra permissions across supported releases.
- Whether polling costs meet the background CPU budget before adding richer history.
- The first external integration for reliable coding-agent thread labels.

## Technical references

- [lsof options and field output](https://github.com/lsof-org/lsof/blob/master/docs/options.md).
- [Apple process interfaces](https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/wrappers/libproc/libproc.h).
- [Apple engineering guidance on libproc compatibility](https://developer.apple.com/forums/thread/837541).
- [Apple App Sandbox overview](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox).
- [Apple Service Management](https://developer.apple.com/documentation/servicemanagement/smappservice).
