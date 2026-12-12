# Margin

- Read [CONTRIBUTING.md](CONTRIBUTING.md) for setup, Xcode commands and releases. Follow [app](Calendr/AGENTS.md) and [test](CalendrTests/AGENTS.md) guidance when touching those targets.
- Keep the native AppKit menu bar and Edge Dock, RxSwift MVVM and local data boundaries. SwiftUI leaf views consume projected state. No WebView, Electron or external backend.
- Use public macOS APIs in Margin modules. Keep upstream exceptions isolated per [private API audit](docs/private-api-audit.md). Respect [phase boundaries](docs/implementation-phases.md) and report only measured performance.
- Preserve user data, working tree changes, upstream copyright and bundled MIT notices. Never modify `references/token-monitor`.
- Work on a topic branch from master. Inspect diffs, make atomic English Conventional Commits and record user-visible changes in CHANGELOG.md. Keep credentials and generated products out of Git.
- CI runs the full Xcode test plan. Run focused checks locally as needed. For requested PR delivery, push the topic branch, use the PR template against master and verify both CI jobs before merging.
- Do not rewrite master, push directly to it, tag, publish or merge without authorization. Reply to review comments only when asked. Never resolve review threads.
