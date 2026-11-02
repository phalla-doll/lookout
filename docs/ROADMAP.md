# Lookout remaining work and release plan

Updated: 2026-11-02

Baseline: source 0.1.0 (8), testing preview; published download remains build 6

Status: M1 implemented with remaining installed-login validation; hosted CI compilation fix awaits a passing run; M2 read-only daemon discovery implemented; M3 directory-rule persistence and Shared association foundation implemented; M4 process-only project reviews implemented. Rule/Shared management controls, target selection, verified session controls, history, and release acceptance remain open.

Complete the first release with persistent project rules, Shared activity, selected project controls, verified browser sessions, local history, and the remaining login and release checks. Validate existing project controls first, then deliver directory rules and Shared activity without waiting for the session shutdown contract. Ship each implementation batch as a usable preview with its limitations recorded.

The [product requirements](PRD.md) define behavior, the [testing guide](TESTING.md) defines reproducible checks, and the [spike report](SPIKE.md) records measured results. This plan provides the implementation order and remaining acceptance work.

## Current baseline

Real process and socket discovery, repository and worktree grouping, search, filters, activity details, temporary project assignment, preferences for monitoring cadence, and both native interface hosts are implemented. Supported development runtimes have reviewed individual and project-batch Stop controls with separate Force Quit reviews.

The full debug and release suites passed on 2026-11-02 in an isolated user app launch context: 75 core and 38 app results, including three skipped opt-in checks. Seven completion-runner regressions also passed. Native project-stop review and project-isolation checks passed earlier that day; see the [dated evidence](TESTING.md#reviewed-project-stopping). The compositor completion issue and current endurance acceptance remain open; see the [foundation follow-up](SPIKE.md#directory-rule-foundation-and-validation-runner) for current evidence. macOS 14 is a deployment target, with runtime coverage so far limited to the development Mac. Current downloads contain Apple silicon binaries and use ad-hoc signing.

## Delivery order

| Milestone | User outcome | Depends on | Relative scope |
| --- | --- | --- | --- |
| M1 Remaining login validation | Lookout starts correctly after signing in and updating | Installed app and a real login session | Small |
| M3 Saved rules and Shared activity | Keep intentional project associations across relaunch | Existing attribution; M2 only for later session rules | Medium |
| M4 Selected project process controls | Stop a chosen subset while preserving other activity | M3 Shared model and existing process controller | Medium |
| M2 Browser sessions | Identify and close one verified automation session | Adapter ownership and reviewed-incarnation investigation | Large |
| M4 Session integration | Include verified sessions in project reviews | M2 controls and M3 session rules | Medium |
| M5 Local history | Understand observed starts, exits, port changes, and action outcomes | Stable session, association, and action models from M2–M4 | Medium |
| M6 Release candidate | Install and use a validated signed release | M1–M5 and release checks below | Large |

Milestone identifiers remain stable; the table gives the revised delivery order. The execution batches below split each milestone into reviewable changes. Scope indicates relative complexity, not a delivery estimate. Estimate session controls only after the M2 investigation. CI, accessibility review, and platform coverage continue through every batch.

## M1 Launch at login

- [x] Add a small Service Management wrapper with injectable status and registration operations, following the current supported Apple API contract at implementation time.
- [x] Add an off-by-default preference that reflects macOS registration status, including approval-required, disabled, and failure states. Reconcile it when Preferences is opened or the app becomes active.
- [x] Distinguish login launch from an ordinary first launch or Finder reopen. Login launch keeps monitoring in the menu bar without opening the activity window; explicit launch and reopen retain their existing behavior.
- [ ] Verify enable, disable, relaunch, and update behavior with an installed app. Treat unsupported development bundle locations explicitly.
- [x] Add focused tests for status transitions and launch intent, then extend the native checklist.

Build 7 adds the implementation and nine focused tests. An isolated installed copy passed enable, disable, relaunch persistence, reopen, and dark-layout checks. Real sign-out/sign-in, external system approval changes, installed updates, and complete accessibility checks remain pending. CI is configured and locally linted; its first hosted run is pending. The opt-in compositor test produced no completion report and needs test-host investigation before counting it as passed. See the [login checklist](TESTING.md#launch-at-login) and [implementation evidence](SPIKE.md#launch-at-login-and-ci-follow-up).

Complete when the installed app starts once at login with the setting enabled, stays disabled when switched off, reports system approval accurately, and preserves explicit window-opening behavior. A real sign-out/sign-in check is required in addition to unit tests. This preview can use local signing; repeat the check with the distribution build in M6.

Primary code areas: `Sources/Lookout/PreferencesView.swift`, `Sources/Lookout/LookoutMain.swift`, and a dedicated login-item service.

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

- [x] Add a versioned local rule store with atomic writes, bounded input, and corruption handling. Keep temporary assignments in memory, tied to the current process identity.
- [ ] Expose saved-rule preview, creation, editing, deletion, and error recovery in the interface.
- [ ] Offer exact supported scopes, such as a canonical working-directory subtree or verified adapter/session characteristic. Show a preview of current matches before saving. Preserve distinct worktrees; do not match on PID alone or treat arbitrary command paths as evidence.
- [ ] Apply temporary assignment, saved rule, verified integration mapping, direct evidence, and parent inference in that order. Equal-priority conflicting rules remain Unassigned with their reasons visible.
- [ ] Add explicit Shared assignment and matching rules. Shared membership requires positive evidence or a user assignment; conflicting project guesses do not create it.
- [x] Recompute associations on rule and snapshot changes, retaining sanitized evidence. Account for each process once, including Shared resources.
- [x] Verify backend relaunch persistence, rule removal, missing folders, worktree isolation, conflicting matches, and invalid stored data. A storage failure must leave live monitoring usable.

Complete when users can save a clearly scoped association, relaunch, inspect why it matched, and remove it. Repeated process launches may match a stable rule, but that match never authorizes termination.

Primary code areas: `Attribution.swift`, `Models.swift`, `AppModel.swift`, Preferences, and project association details.

Deliver directory rules first. A rule matches the observed canonical working directory on path-component boundaries, never an executable or arbitrary command argument. Repository/worktree boundaries remain distinct: a rule must not silently absorb a separately detected nested project or worktree. Session-name and namespace rules wait for the verified session identity contract. Temporary and saved assignments can target a project or Shared; Shared is an explicit association state, distinct from Unassigned and from a missing project path.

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

## Execution batches

These batches address the agreed priorities and carry the existing release scope through acceptance. Begin with batch 0, then batches 1–3. The read-only investigation in batch 4 can proceed independently once baseline checks are reliable; its unresolved shutdown contract must not hold up directory rules or process selection. Continue with history and release acceptance after the relevant models stabilize.

### Batch 0 — Establish reliable validation

- [x] Run debug/release suites and disposable workspace checks in a supported ordinary-user launch context. Record test counts, skips, build, OS, and toolchain; distinguish native-boundary inspection failures from product failures.
- [ ] Obtain a completed hosted CI run and verify its DMG/checksum artifact. Fix runner, toolchain, or packaging issues revealed by execution; configuration alone is not completion evidence.
- [x] Make missing test completion fail validation, including skipped compositor tests, with focused report-check regressions and CI integration.
- [ ] Resolve the compositor host's intermittent zero exit without completion and consistently demonstrate covered, revealed, and closed window transitions.
- [ ] Recheck the current project review, Cancel/Return behavior, mixed eligibility, retained outcomes, and project isolation with disposable processes.
- [x] Keep README, PRD, design, and testing summaries consistent about implemented process batches and unavailable session controls.

Done when repeatable checks produce explicit completion evidence and the current Stop flow has dated results. Track real login/update, accessibility, and compatibility checks separately; do not mark them passed through unit-test results.

### Batch 1 — Persist directory rules and resolve associations

- [x] Introduce a versioned rule schema with stable rule IDs, canonical directory scope, and project or Shared destination. Define documented count/size limits and supported schema behavior before implementing the store.
- [x] Add an atomic local store off the main actor, with bounded decoding, corruption/unsupported-version handling, and save errors exposed through app state. Keep monitoring usable on failure and preserve the last usable rules; a failed save must not appear persisted. Error presentation follows in batch 2.
- [x] Extend the association model and resolver for project, Shared, and Unassigned destinations while retaining existing temporary assignments and precedence. Equal-ranked rules with different destinations remain Unassigned, including project-versus-Shared conflicts.
- [x] Recompute effective associations from current source evidence whenever rules or snapshots change. Track association revisions so edits, deletion, or assignment changes invalidate open stop reviews, including an edit made while an execution refresh is awaiting completion.
- [x] Add focused store/resolver tests for relaunch, failed writes, invalid data, path-prefix lookalikes, symlinks, missing folders, nested projects, worktree separation, precedence, and conflicts.

Done when a saved directory rule survives relaunch, matches only its documented scope, and can be removed to restore evidence-based attribution. Rule matches never grant stop eligibility.

### Batch 2 — Expose rule management and Shared activity

- [ ] Add an explicit choice between a temporary identity assignment and a saved directory rule. Preview current matches and conflicting evidence before saving, using the full snapshot rather than the current search results.
- [ ] Add a Preferences rule list with scope, destination, edit/delete controls, and storage-error states. Missing or inaccessible folders remain explainable and editable.
- [ ] Add temporary Shared assignment and saved Shared destinations. Give Shared its own outline group and details explanation; count each process once and exclude Shared from project Stop membership.
- [ ] Keep selection, search, details, group totals, and the two interface hosts consistent after rule edits and relaunch. Update privacy copy for persisted rules without claiming history exists yet.
- [ ] Verify keyboard/VoiceOver operation, long paths, both appearances, relaunch persistence, rule deletion, and project A/project B/Shared isolation.

Done when a user can preview, save, inspect, edit, and delete an association, and shared tooling stays visible without becoming part of a project's stop scope.

### Batch 3 — Select project Stop targets

- [ ] Add identity-bound checkboxes to eligible targets, Select all/None, and a selected count. Initially select the eligible processes to preserve the current batch behavior; excluded targets remain visible with reasons and cannot be selected. Disable Stop with no selection.
- [ ] Freeze selected identities and association evidence at confirmation. Retain the current conservative full-project membership check; changed scope requires a new review and never silently selects new activity.
- [ ] Report unchecked targets as not requested, separately from excluded and attempted targets. Preserve per-target partial outcomes and release unused controller reviews on completion or dismissal.
- [ ] Offer a separate Force Quit review containing only selected original targets confirmed still running. Allow selection within that survivor list; unchecked originals and replacement identities never enter the request.
- [ ] Extend project action tests for subset selection, zero selection, selection changes, rule edits during refresh, expiry, cancellation, mixed outcomes, duplicate actions, and Force Quit subsets. Verify a disposable project with two selected targets and one unchecked target while another project and Shared activity survive.

Done when exactly the reviewed selection receives requests and the results explain every listed target. Keep browser/session targets excluded until batch 4 establishes their action contract.

### Batch 4 — Verify browser ownership, then gate session controls

- [ ] Recheck the installed tool and current upstream contract; record the supported-version matrix and missing/unsupported behavior. Use isolated, disposable sessions without touching existing user sessions.
- [ ] Establish independently verified daemon, browser, and dedicated-helper membership with no double counting. Exercise stale metadata, name reuse, helper churn, unrelated browsers, discovery limits, permission loss, timeouts, and cancellation.
- [ ] Produce a decision record with a demonstrated shutdown operation bound to the reviewed session incarnation, or evidence explaining why that operation is unavailable. A reusable name followed by a precheck is insufficient. Keep this investigation bounded to one supported version before expanding compatibility.
- [ ] Add explicit adapter capabilities for discovery, membership, and optional reviewed shutdown. Show unavailable capabilities accurately and keep generic discovery usable.
- [ ] If the contract is demonstrated, implement session review, independent outcome checks, overlapping process/session action prevention, verified session rules, and integration into project selection. Prove Alpha closes while Beta, an unrelated browser, Shared activity, and replacements survive.

Decision gate: enable session controls only after incarnation-bound shutdown and membership tests pass. If the contract requires an upstream change, record that dependency and continue independent work. Before release, resolve it or explicitly agree a narrower PRD release scope; discovery-only support does not complete the current M2 acceptance criteria.

### Batch 5 — Add bounded local history

- [ ] Implement the M5 event and persistence requirements after association/action models stabilize. Start with observed lifecycle, port/association changes, and reviewed outcomes; add session events only for verified session identities.
- [ ] Add seven-day default retention plus a documented size bound, filtering, clear-history, corruption/write-failure handling, and relaunch/wake observation-gap behavior.
- [ ] Verify no false exits from partial/failed scans, no duplicate events across relaunch, clock-change handling, and sentinel-secret absence from disk, UI, clipboard, diagnostics, and errors.
- [ ] Update privacy descriptions and repeat native endurance and reference-workload performance checks with persistence enabled.

Done when useful sanitized events survive relaunch, storage stays bounded, and clearing history preserves rules and preferences.

### Batch 6 — Complete release acceptance

- [ ] Complete actual sign-out/sign-in, external approval changes, and installed update tests for launch at login. Schedule these in a suitable user session rather than disrupting an active development session.
- [ ] Finish the keyboard/VoiceOver and appearance/accessibility matrix for rules, Shared, selected Stop, sessions, and history. Complete native endurance, sleep/wake, permission-loss, churn, and reference-workload checks.
- [ ] Test installed bundles on the candidate minimum and current macOS versions. Record inspection and action support separately; revise the supported minimum if necessary. Keep Intel distribution dependent on separate evidence.
- [ ] Arrange Developer ID/notarization access and clean-Mac test environments early. Sign, notarize, staple, and validate installation, update, login launch, settings preservation, and disposable actions from the intended distribution build.
- [ ] Record dated outcomes for all 14 PRD scenarios, resolve or explicitly revise release-critical gaps, increment build metadata, and reconcile documentation, supported-tool matrix, release notes, and checksums before publishing the next preview/candidate.

Done when the M6 checklist is backed by reproducible evidence. Access to additional Macs/OS versions, a real login session, distribution credentials, and any required upstream session change are tracked dependencies rather than assumed passes.

## Next implementation batch

Batch 1's backend and app-state foundation is implemented with twelve core and five app regressions. Final review added external-change detection and nonblocking save coordination between Lookout instances, plus stricter test-completion accounting. Next implement batch 2's match previews, rule management, Shared-assignment controls, and error presentation before extending project Stop selection. Continue batch 0's hosted CI/packaging evidence and compositor-host investigation. The 2026-11-02 hosted workflow failed on the entry-point filename; the rename to `LookoutMain.swift` awaits a hosted pass. Unchecked items remain open rather than implied by the backend tests.

## Deferred work

Additional automation adapters, exact coding-agent thread integrations, Docker/container control, saved views, notifications, project aliases, broad classification rules, automatic shutdown policies, and remote monitoring stay outside this release plan. Intel distribution follows separate compatibility evidence. These items should not delay completion of the first-release scope above.
