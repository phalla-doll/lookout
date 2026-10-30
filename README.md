# Lookout

A native macOS menu-bar app for seeing which ports, development servers, workers, and automation sessions are running across your projects.

Built around SwiftUI, with a clean interface that follows macOS conventions. The menu-bar popover is the primary interface.

## Product documentation

- [Product requirements](docs/PRD.md)
- [Interface design brief](docs/DESIGN.md)
- [Interactive UI layout studies](ui-preview.html) — standalone HTML with three variations; open directly in a browser.

## Project status

Product planning. The app has not been implemented yet.

The first release focuses on discovering local activity, grouping it by project, explaining ownership, and providing deliberate stop controls. Exact chat-thread attribution and deeper container integrations follow later.

The next milestone is a technical spike to validate unprivileged process and socket inspection, project and session attribution, menu-bar behavior, and collection cost on the proposed supported macOS versions. Its recorded results determine the provider strategy and deployment target before building the read-only prototype. Stop controls follow verified identity and target-scope checks. See the [implementation gates](docs/PRD.md#technical-spike-implementation-gates) for completion criteria.
