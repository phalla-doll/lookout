# Lookout Interface Design Brief

Lookout should feel like a carefully made macOS utility: clear hierarchy, restrained detail, familiar controls, and precise interaction. The menu-bar popover and persistent activity window share the same layout and state. The product's visual finish is a release requirement. The current testing preview supports reviewed stopping of individual supported development runtimes and project process batches. Target selection, session shutdown, complete project shutdown including managed services, and full release acceptance remain later work in the [execution plan](ROADMAP.md#execution-batches).

## Design principles

- Make project names, ports, and running state readable at a glance.
- Use spacing and alignment to organize information before adding borders or containers.
- Reveal technical detail when requested.
- Make process controls easy to find and deliberate to execute.
- Use native behavior so the interface feels predictable across mouse, keyboard, and assistive technologies.

## Visual direction

Use **SF Rounded** throughout the app interface through the system rounded font design, with standard macOS text sizes and weights. Use monospaced digits for ports, durations, and resource measurements where changing numbers would otherwise shift alignment. Keep full command lines and paths in details, with wrapping and selectable text. Use **SF Symbols** for interface icons, including navigation, activity types, actions, status, and the menu-bar icon.

Use semantic system colors and a neutral surface. Reserve the accent color for selection and primary navigation. Use warning and destructive colors only where they communicate a specific state or action. Avoid gradients, decorative charts, oversized headings, and excessive badges.

Use SF Symbols at consistent sizes and optical weights. The menu-bar icon should be a simple lookout or observation motif, recognizable as a monochrome template image at small sizes. Validate the final symbol on light and dark backgrounds before choosing it.

Prefer system popover materials and native selection treatments. Respect Reduce Transparency by using an opaque surface. Keep shadows and separators within platform conventions.

## Popover layout

Start with an approximately 460-point-wide popover, then validate with real project names and accessibility settings. Height adapts to available screen space with a scrollable activity list. These dimensions are starting points, not constraints that justify clipping.

The content order is:

1. A compact Lookout title, a quiet freshness indicator, and refresh and preferences controls.
2. Search with a standard macOS search field treatment.
3. A compact filter control for Projects, Automation, and All processes.
4. Expandable project groups with aligned activity rows.
5. A quiet footer with totals and an overflow menu containing Quit Lookout.

Use a consistent spacing scale, beginning with 4, 8, 12, and 16 points. Keep controls aligned to shared leading and trailing edges. Prefer continuous rows with subtle group separation over a stack of heavily bordered cards.

The current filter is a 40-point capsule with three equal-width, 32-point tab targets and 13-point SF Rounded labels. Its selected pill uses Liquid Glass on macOS 26+, with a solid outlined fallback on older systems or when transparency is reduced or contrast increased. The surrounding track uses a standard surface. The search field shares the capsule shape. Do not add an accent-colored tab focus border; retain keyboard navigation and the selected accessibility trait. Command-1/2/3 switches filters, and Left/Right moves between focused tabs. Reduce Motion disables the selection animation.

## Project and activity rows

A project row leads with a disclosure indicator and project name. Secondary content shows concise activity and resource summaries. Reveal the folder path in details or help text when two projects have the same name.

An activity row leads with a small symbol and readable name. Put a port or session label next to the name when it is central to identification. Keep resource metrics aligned at the trailing edge. Additional ports can appear in the expanded detail rather than forcing a wide badge collection into the row.

Show navigation and copy actions contextually. Stop appears as a clearly labeled action in activity details for supported targets, with a visible reason when unavailable. Do not place an unlabeled destructive icon where a user is likely to click while selecting a row. Contextual actions must also be reachable by keyboard and VoiceOver.

## Details and stop review

Details replace the list in either host and retain a clear back action. Present the activity name, observed state, and PID first, then a memory/CPU/runtime summary, port bindings, project association, and the redacted command. Keep secondary identity fields, executable, and working directory in an expandable **Process details** section. Long paths and commands wrap and remain selectable; essential information must not depend on hover tooltips.

Use subtle 18-point rounded content surfaces and capsule actions. The back control uses Liquid Glass where available; content cards use standard surfaces with an opaque Reduce Transparency fallback. The service menu offers HTTP and HTTPS explicitly for each TCP binding. A worker with no sockets shows **No open ports**. Copy command confirms **Copied** briefly. After a process disappears, retain its last observed details with a notice, hide temporary-assignment controls, and show final runtime as unavailable.

Preferences shares the detail view's back control, rounded surfaces, capsule actions, and 16-point outer margins. Keep monitoring intervals in aligned rows with compact selection menus, privacy explanations beneath short labels, and app actions together in the About card. Copy diagnostics briefly confirms **Copied**; planned features live under **Coming later**. Content scrolls independently of the fixed version and Quit footer on shorter displays.

Label polling choices **While visible** and **In background**. Either a partially visible activity window or popover uses the visible cadence; fully covered, hidden, minimized, and closed surfaces use the background cadence. Background snapshots update monitoring state without rebuilding the outline. Revealing the interface immediately prepares the latest cached snapshot, retaining search, filter, and selected details. Disclosure state is retained for observed projects and removed when a project disappears from the complete snapshot.

Association details show the evidence used and any conflicting sources. Unresolved conflicts offer Assign project and remain outside project stop selections. Command text, evidence, and copy actions use the same sanitized values; show Command unavailable when safe redaction cannot be established.

Stop confirmations are hosted in the persistent activity window. The popover offers Review in window, preserving the selected identity without sending a request. In the current single-process flow, the review names the executable and PID and explicitly excludes helpers and replacements. Future session reviews must name the session and list any verified dedicated helpers. Default focus stays on Cancel. Force Quit is a separate explicit action after an ordinary stop leaves the same target running.

Keep ordinary refresh feedback subtle. After stopping activity, show a concise outcome and preserve enough context to understand what happened even if the row disappears.

## Required interface states

| State | Presentation |
| --- | --- |
| Initial scan | Lightweight progress with an explanation that local activity is being scanned. |
| No relevant activity | Calm empty state saying no development activity was found, with Refresh and All processes actions. |
| No search results | Show the search term and a clear-search action. |
| Unassigned activity | A normal group with an explanation and an Assign project action. |
| Conflicting project evidence | Keep activity in Unassigned, explain the conflicting sources in details, and offer Assign project. A conflict alone does not imply Shared activity. |
| Partial permissions | Inline explanation for unavailable fields; retain accessible activity. |
| Stale snapshot | Show last successful update and a Retry action. |
| Stop pending | Disable duplicate actions for the selected identity and show progress. |
| Stop failed | Keep the target visible, show the reason, and offer applicable next actions. |
| Process restarted | Identify the replacement activity and explain the observed restart. |
| Shared activity | Label its shared association without duplicating resource totals. |

## Interaction and accessibility

Opening the popover should make search readily accessible without swallowing expected keyboard navigation. Escape dismisses transient views in a predictable order. Preserve focus and expanded groups across updates; do not reorder rows while the user is interacting with them.

Use standard controls and accessible names. Announce important action results without announcing every polling update. Support VoiceOver, increased contrast, supported text-size changes, Reduce Motion, and Reduce Transparency. Color is supplementary to text and symbols.

Use short native transitions only to clarify disclosure and navigation. Avoid decorative animations and continuously pulsing status indicators.

## Visual acceptance

Before release, inspect the actual menu-bar popover on the smallest supported display and an external display, in both appearances. Validate long repository names, duplicate project names, IPv6 addresses, many ports, empty states, errors, keyboard focus, and stop reviews.

No essential label or action may be clipped. Numeric updates must not shift neighboring controls. The default view should remain readable with 20 projects through search, disclosure, and scrolling. Review screenshots at actual display size rather than relying only on enlarged previews.
