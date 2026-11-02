# Lookout remaining work and release plan

Updated: 2026-10-31

Baseline: 0.1.0 (6), testing preview

Status: M1 implemented with remaining installed-login validation; CI configured; M2 read-only daemon discovery implemented with browser/helper membership and shutdown pending

Complete the first release by adding launch at login, verified browser sessions, persistent project rules, reviewed project controls, and local history. Start release validation alongside feature work. Ship each milestone as a usable preview before moving to the next.

The [product requirements](PRD.md) define behavior, the [testing guide](TESTING.md) defines reproducible checks, and the [spike report](SPIKE.md) records measured results. This plan provides the implementation order and remaining acceptance work.

## Current baseline

Real process and socket discovery, repository and worktree grouping, search, filters, activity details, temporary project assignment, preferences for monitoring cadence, and both native interface hosts are implemented. Supported development runtimes have reviewed individual and project-batch Stop controls with separate Force Quit reviews.

The standard test suite passed on 2026-10-31. The native compositor and endurance checks are opt-in and were skipped in that run; earlier local measurements remain recorded in the spike report. macOS 14 is a deployment target, with runtime coverage so far limited to the development Mac. Current downloads contain Apple silicon binaries and use ad-hoc signing.

## Delivery order

| Milestone | User outcome | Depends on | Relative scope |
| --- | --- | --- | --- |
| M1 Launch at login | Lookout is available after signing in | Existing native app lifecycle | Small |
| M2 Browser sessions | Identify and close one verified automation session | Adapter compatibility investigation | Large |
| M3 Saved rules and Shared activity | Keep intentional project associations across relaunch | M2 session identity contract for session rules | Medium |
| M4 Reviewed project controls | Stop selected supported activity belonging to a project | M2, M3, existing process controller | Large |
| M5 Local history | Understand observed starts, exits, port changes, and action outcomes | Stable session, association, and action models from M2–M4 | Medium |
| M6 Release candidate | Install and use a validated signed release | M1–M5 and release checks below | Large |

Scope indicates relative complexity, not a delivery estimate. Estimate M2 after its compatibility investigation. CI, accessibility review, and platform coverage begin with M1 and continue through every milestone.

## M1 Launch at login

- [x] Add a small Service Management wrapper with injectable status and registration operations, following the current supported Apple API contract at implementation time.
- [x] Add an off-by-default preference that reflects macOS registration status, including approval-required, disabled, and failure states. Reconcile it when Preferences is opened or the app becomes active.
- [x] Distinguish login launch from an ordinary first launch or Finder reopen. Login launch keeps monitoring in the menu bar without opening the activity window; explicit launch and reopen retain their existing behavior.
- [ ] Verify enable, disable, relaunch, and update behavior with an installed app. Treat unsupported development bundle locations explicitly.
- [x] Add focused tests for status transitions and launch intent, then extend the native checklist.

Build 7 adds the implementation and nine focused tests. An isolated installed copy passed enable, disable, relaunch persistence, reopen, and dark-layout checks. Real sign-out/sign-in, external system approval changes, installed updates, and complete accessibility checks remain pending. CI is configured and locally linted; its first hosted run is pending. The opt-in compositor test produced no completion report and needs test-host investigation before counting it as passed. See the [login checklist](TESTING.md#launch-at-login) and [implementation evidence](SPIKE.md#launch-at-login-and-ci-follow-up).

Complete when the installed app starts once at login with the setting enabled, stays disabled when switched off, reports system approval accurately, and preserves explicit window-opening behavior. A real sign-out/sign-in check is required in addition to unit tests. This preview can use local signing; repeat the check with the distribution build in M6.

Primary code areas: `Sources/Lookout/PreferencesView.swift`, `Sources/Lookout/main.swift`, and a dedicated login-item service.

## M2 Verified browser sessions

### Establish the adapter contract

- [x] Record the installed agent-browser version and inspect its supported discovery, metadata, and session-close interfaces using current upstream documentation and disposable sessions.
- [ ] Prove discovery does not create a browser, and establish how to bind a session and its helpers to current process identities.
- [x] Investigate session-name reuse and the interval between validation and shutdown. Document whether the tool can close the reviewed session incarnation without targeting a replacement.
- [ ] Record supported versions, available fields, missing-tool behavior, timeouts, and sanitized errors in `SPIKE.md`.

The [agent-browser contract investigation](SPIKE.md#agent-browser-contract-investigation) covers installed version 0.39.4 and two disposable sessions. Build 8 adds nonmutating metadata inventory and verifies daemon identity through the kernel socket peer; browser/helper membership remains unavailable. CLI close still accepts a reusable name without a reviewed incarnation token. No adapter controls are enabled.

Discovery can ship independently. Keep session shutdown unavailable if the tool cannot bind the operation to the reviewed session incarnation; a name alone is insufficient. Resolve that limitation before counting M2 complete for the first-release scope, or explicitly revise the release scope in the PRD.

### Add discovery and presentation

- [ ] Introduce an adapter interface in LookoutCore with bounded, cancellable discovery and optional reviewed shutdown capabilities. Reuse the owned command runner and structured argument handling.
- [x] Validate the bounded daemon label, namespace, and version fields before they enter snapshots, the UI, or exports. Keep raw metadata transient and do not read config/restore payloads.
- [ ] Represent verified sessions and helper membership separately from ordinary process ancestry. Count each process once in resource totals.
- [ ] Show session labels, association evidence, helper membership, and unavailable states in the outline, details, search, and Automation filter.
- [x] Keep generic browser activity available when the adapter is absent, unsupported, or cannot validate metadata.

The read-only portion now includes daemon labels in outline rows, search, and details, plus aggregate discovery diagnostics. Missing/unsupported metadata and capability failures retain generic activity. Remaining M2 work is verified browser/helper membership, complete adapter capability interfaces, broader compatibility fixtures, and reviewed session shutdown. See [discovery validation](TESTING.md#browser-session-discovery).

### Add reviewed session shutdown

- [ ] Freeze the session identity and verified affected membership in the review; invalidate it on material scope changes.
- [ ] Serialize session and process actions that overlap identities. Cancel remains the default and never invokes the tool.
- [ ] Use the verified session-specific close operation, then independently observe outcomes. Tool success alone does not mean Stopped, and inspection failure means Outcome unavailable.
- [ ] Verify two disposable named sessions: close one while the other and an unrelated browser remain running. Exercise stale metadata, name reuse, helper churn, timeout, cancellation, and unsupported versions.

Complete when two sessions remain distinguishable, discovery never changes the session count, and a reviewed close affects only its verified session. Do not expand generic browser signalling permissions to bypass adapter limitations.

Primary code areas: LookoutCore adapter and session models, `SystemCollector.swift`, `AppModel.swift`, activity outline/details, and review presentation.

## M3 Saved project rules and Shared activity

- [ ] Add a versioned local rule store with atomic writes, bounded input, corruption handling, and explicit edit/delete controls. Keep temporary assignments in memory, tied to the current process identity.
- [ ] Offer exact supported scopes, such as a canonical working-directory subtree or verified adapter/session characteristic. Show a preview of current matches before saving. Preserve distinct worktrees; do not match on PID alone or treat arbitrary command paths as evidence.
- [ ] Apply temporary assignment, saved rule, verified integration mapping, direct evidence, and parent inference in that order. Equal-priority conflicting rules remain Unassigned with their reasons visible.
- [ ] Add explicit Shared assignment and matching rules. Shared membership requires positive evidence or a user assignment; conflicting project guesses do not create it.
- [ ] Recompute associations on rule and snapshot changes, retaining sanitized evidence. Account for each process once, including Shared resources.
- [ ] Verify relaunch persistence, rule removal, missing folders, worktree isolation, conflicting matches, and invalid stored data. A storage failure must leave live monitoring usable.

Complete when users can save a clearly scoped association, relaunch, inspect why it matched, and remove it. Repeated process launches may match a stable rule, but that match never authorizes termination.

Primary code areas: `Attribution.swift`, `Models.swift`, `AppModel.swift`, Preferences, and project association details.

## M4 Reviewed project controls

An initial process-only implementation is available: each project row opens a review in the persistent window, includes all observed project members regardless of search/filter, shows excluded targets, and stops eligible runtime identities concurrently. A fresh scan before execution rejects changed scope. Per-target results remain visible after exit; original survivors can receive a separate Force Quit review. Individual and project actions cannot overlap. Browser/session controls, Shared assignments, target checkboxes, and verified supervisor restart evidence remain open, so this milestone is not complete.

- [ ] Add explicit selection of supported activity within one project and a review listing the exact processes or sessions, excluded activity, and available scope evidence.
- [ ] Revalidate current membership, identity, owner, protections, and conflicts before execution. Changed scope requires a new review; replacement processes are never silently added.
- [ ] Initially restrict ordinary process targets to the existing runtime allowlist. Exclude Shared activity, databases, unverifiable helpers, and unsupported targets from project stop. Dedicated helpers require independent verification and action eligibility.
- [ ] Reuse the process controller and M2 session actions rather than broad process-name or descendant termination. Prevent overlapping process/session targets and concurrent duplicate actions across both hosts.
- [ ] Report per-target outcomes and a project summary, including partial success and unavailable outcomes. Force Quit remains a separate review for eligible original identities after confirmed ordinary-stop failure.
- [ ] Investigate supervisor restart evidence. Report Restarted only with a verified link to a replacement; matching port or process name is insufficient. Otherwise retain the original exit outcome and show the newly observed activity separately.
- [ ] Verify project A stopping leaves project B, Shared resources, unrelated siblings, and replacements running. Cover cancellation, mixed eligibility, expired reviews, changed rules, identity reuse, and partial inspection failures.

Complete when the reviewed selection is the entire authorized scope, each outcome is independently checked, and unrelated activity survives. The PRD restart scenario remains open wherever replacement attribution cannot be verified.

Primary code areas: `ProcessStopController.swift`, `AppModel.swift`, project outline, and review/result views.

## M5 Local activity history

- [ ] Derive First seen, observed exit, port change, and association change events from successful comparable snapshots. Record reviewed action outcomes separately. Failed or partial collection must not create false exit events.
- [ ] Preserve process boot/start identity and session incarnation in events. On relaunch or wake, describe observation gaps; do not invent launch or exit times during those gaps or classify every recovered activity as a new launch.
- [ ] Persist a minimal, versioned event schema in a bounded local store, with seven-day retention by default, an additional size limit, and a clear-history control. Keep disk work off the main actor and handle migration or corruption without blocking monitoring.
- [ ] Persist only sanitized necessary metadata. Avoid command and raw adapter payload storage; use sentinel tests to check on-disk data after relaunch as well as UI, clipboard, diagnostics, and error paths.
- [ ] Add a compact timeline with project, session, event, and time filters. Clearly distinguish observed events from exact runtime facts.
- [ ] Update privacy copy when persistence is introduced, including the existing no-history statements in Preferences and README. Clear history without deleting rules or monitoring preferences.
- [ ] Verify retention, duplicate suppression, relaunch reconciliation, clock changes, gaps, failed writes, and clear-history behavior. Repeat the performance checks with history enabled.

Complete when events remain useful after relaunch, storage stays bounded, and unavailable observations do not become fabricated lifecycle events.

## Release work throughout implementation

| Workstream | Start | Completion evidence |
| --- | --- | --- |
| CI and packaging | M1 | Select a runner with the required Swift toolchain and SDK; run debug/release tests, disposable workspace checks, release app build, strict signature verification, and DMG packaging. Use local ad-hoc signing for pull requests; keep distribution credentials out of those jobs. |
| Accessibility and native UI | Each milestone | Keyboard navigation, VoiceOver, light/dark appearance, increased contrast, Reduce Motion, Reduce Transparency, narrow screens, long paths, and popover/window handoffs pass for all added flows. |
| macOS and architecture coverage | M1 | Test candidate minimum and current macOS releases from installed bundles. Record read-only coverage and action availability separately. Keep Apple silicon as the initial release artifact; add Intel only after runtime and native-boundary checks. Adjust the advertised minimum if macOS 14 cannot be supported. |
| Reliability and compatibility | M2 | Verify sleep/wake, clock changes, rapid churn, stale/partial snapshots, missing tools, permission loss, and unsupported native interfaces. Unsafe action capabilities stay disabled. |
| Signing and distribution | M1 preparation, M6 final verification | Establish Developer ID access and notarization credentials; sign the hardened build, notarize, staple, and validate a DMG install, update, and launch on a clean Mac. Test login registration and disposable actions from that build. |
| Performance | Baseline and after M2, M5 | Exercise approximately 1,000 processes, 100 listeners, and 20 project groups; record hardware, workload, app build, and measurement limits. |

Performance acceptance retains the PRD targets: cached interface response within 300 ms, first useful snapshot within three seconds, background average below one percent of one CPU core over ten minutes including collection helpers, and resident memory under 150 MB on the reference workload. Repeat native endurance and real occlusion checks after changes to collection, persistence, or host lifecycle.

Access to suitable macOS test environments and Developer ID credentials is an external dependency for M6. Continue feature development and local validation while arranging those resources; neither is needed to write the implementation.

## M6 Release candidate acceptance

- [ ] M1–M5 completion evidence is recorded in the testing guide and spike report.
- [ ] All 14 PRD acceptance scenarios have dated results for the candidate build and supported environment. Keep unverified or limited cases visible; resolve release-critical limitations or explicitly revise scope before release.
- [ ] Debug/release suites and disposable integrations pass. Run opt-in native visibility/endurance checks explicitly and complete manual accessibility checks.
- [ ] Reference-workload performance, installed-app permission behavior, supported macOS coverage, and all enabled action boundaries pass.
- [ ] Developer ID signing, notarization, stapling, clean installation, update with settings preserved, login launch, and checksum verification pass.
- [ ] README, Preferences, release notes, version/build values, supported-tool matrix, known limitations, and download instructions describe the actual release.
- [ ] Quit, update, and uninstall flows leave monitored activity running. Document disabling launch at login before removal and how to remove local settings/history if desired.

## Acceptance ownership

| PRD scenarios | Main milestone | Remaining emphasis |
| --- | --- | --- |
| 1, 2, 9 | Existing monitoring, rechecked in M6 | Project/port search, workers without listeners, IPv4/IPv6 and binding labels |
| 3 | M2 | Verified sessions, helper grouping, isolated shutdown, discovery without launch |
| 4, 5 | M4 and existing individual controls | Verified exit, eligible restart attribution, identity reuse rejection |
| 6, 13, 14 | M3–M4 | Shared isolation, stronger evidence, conflicts, review invalidation |
| 7, 8 | M2–M4 and M6 | Unavailable fields, detached processes, limits on attribution |
| 10 | M2, M3, M5 | Sanitized adapter/rule/event data across memory, exports, disk, and relaunch |
| 11, 12 | Every milestone and M6 | Accessibility and quitting without affecting monitored activity |

## Current implementation batch

1. Implemented the M1 service, preference, launch-intent handling, and focused tests; remaining installed-login checks are listed above.
2. Added and locally linted CI with the existing disposable fixtures; the first hosted run is pending.
3. Extended the installed-app checklist and recorded local evidence. Investigate the compositor test host's missing completion report.
4. Implemented read-only M2 metadata inventory and daemon identity checks. Next verify dedicated browser/helper membership before designing reviewed session shutdown.

## Deferred work

Additional automation adapters, exact coding-agent thread integrations, Docker/container control, saved views, notifications, project aliases, broad classification rules, automatic shutdown policies, and remote monitoring stay outside this release plan. Intel distribution follows separate compatibility evidence. These items should not delay completion of the first-release scope above.
