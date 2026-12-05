# Vapor for macOS (`vapor-mac`) — Agent Instructions

## Native macOS UI & Performance Standard

- **Always use custom Rex-native UI components**: Never use stock macOS `Menu`, `NSMenu`, `NSPopover`, `Picker`, `NSPopUpButton`, `.contextMenu`, or stock Aqua toggles/buttons/chrome in Vapor menu bar or Mac app surfaces. Use `VaporMenuTrigger` + `VaporOverlayCoordinator` (with full `Esc` / `↑` / `↓` / `Return` keyboard navigation and auto-flipping root overlay positioning), `VaporMiniSegmented`, `VaporToggleStyle`, and `VaporActionButtonStyle`.
- **GPU-composited 120Hz smooth scrolling**: Never use raw SwiftUI `ScrollView` for main content lists or subpages. Use `VaporSmoothScrollView` (layer-backed `NSScrollView` + `VaporGPUClipView` with `layerContentsRedrawPolicy = .onSetNeedsDisplay` and custom matte `VaporOverlayScroller`) so scrolling feels buttery smooth and instantaneous like Zed.
- **Always release & auto-update**: After merging user-facing changes to `main`, bump `VaporMacVersion.current` + `buildNumber` in `Sources/VaporMacCore/Models.swift`, push the matching `vX.Y.Z` tag so GitHub Actions publishes the signed Sparkle release, AND immediately bundle (`scripts/bundle-app.sh`), install to `/Applications/Vapor.app`, and relaunch `Vapor.app` locally for an instant dev loop.

## Architecture & Linux-First CI

- **`VaporMacCore`** (`Sources/VaporMacCore/`) is 100% Foundation-only and Linux-compatible. All wire models, reducers, formatters, discovery helpers, and `FlightRecorder` live here and are tested on Linux CI (`swift test --filter VaporMacCoreTests`) alongside `budgets.json` latency/duration gates.
- **`VaporApp`** (`Sources/VaporApp/`) is the thin macOS 14+ SwiftUI + AppKit menu bar shell (`#if os(macOS)`). Always verify macOS builds with:
  ```bash
  swift build --disable-sandbox -Xswiftc -warnings-as-errors
  ```
- Run `ci-cost-lint` before opening a PR on public repositories:
  ```bash
  uv run --offline --with pyyaml python3 /Users/bg/src/hraness-github/scripts/ci-cost-lint.py /Users/bg/src/vapor-mac --visibility public
  ```

## Live Observability & Diagnostics

- **CLI health check**: Run `vapor doctor --json` to inspect `vapord`, `vapor-browser`, and local profile health.
- **Flight Recorder JSONL**: `VaporApp` appends structured `FlightEvent` records (`ts`, `level`, `event`, `detail`, `ms`) to `~/Library/Logs/vapor-mac.jsonl` (auto-truncated at 2 MB). Override the path with `VAPOR_MAC_LOG_PATH`.
- **On-demand `SIGUSR1` state dump**: Send `kill -USR1 <vapor-pid>` to atomically write a `DiagnosticsSnapshot` to `~/Library/Logs/vapor-mac-state.json` (or `VAPOR_MAC_STATE_PATH`). Users can also click **Copy Diagnostics** in Settings (`vapor.settings.copyDiagnostics`).
- **In-memory endpoint overrides**: Set `VAPOR_DAEMON_URL` and `VAPOR_BROWSER_URL` to point `Vapor` at a mock or staging server without mutating `UserDefaults`.

## Automated UI Dogfooding (`agent-desktop`)

Never run macOS UI tests directly on the owner's active workstation screen. Run the deterministic scenario-server + `agent-desktop` dogfood harness through `host-run`:

```bash
host-run --lane=mac-ui --label=vapor-mac-dogfood --artifacts=dist/dogfood -- bash scripts/dogfood-ui.sh
```

The harness starts `scripts/scenario-server.py` (zero-dependency mock `vapord` + `vapor-browser` with scenarios `active-workspace`, `offline`, `empty-pool`, `limit-storm`, `browser-missing`), launches `Vapor` with `VAPOR_MAC_WINDOW_MODE=1` into a `370×520` titled window, drives Tasks/Dispatch/Pool/Browser/Activity/Add Account/Settings via `.accessibilityIdentifier(...)`, verifies `SIGUSR1` state capture, and saves screenshots + logs to `dist/dogfood`.

To smoke-test the scenario server standalone (headless, no UI):

```bash
python3 scripts/scenario-server.py --self-test
```

## Home View Journeys

Start with the pinned journey map:

```bash
bunx --package https://github.com/hraness/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra map
```

Replay the real SwiftUI Home views with synthetic state and inspect every checkpoint:

```bash
host-run --lane=mac-native --mode=heavy --label=vapor-home-journey -- bunx --package https://github.com/hraness/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk home-accounts-and-tasks
host-run --lane=mac-native --mode=heavy --label=vapor-home-recovery -- bunx --package https://github.com/hraness/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk home-daemon-recovery
host-run --lane=mac-native --mode=heavy --label=vapor-project-picker -- bunx --package https://github.com/hraness/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk project-picker
host-run --lane=mac-native --mode=heavy --label=vapor-needs-you -- bunx --package https://github.com/hraness/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk needs-you-badge
host-run --lane=mac-native --mode=heavy --label=vapor-compose -- bunx --package https://github.com/hraness/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk compose-a-prompt
```

These journeys require macOS and render offscreen with activation prohibited. They inspect the Needs you, Working and Ready sections, long project labels, many sessions with a multiline composer, attachment chips, finished-only history, the searchable project picker with worktrees, the menu bar count badge, and daemon-offline recovery affordances; they do not exercise network or click behavior. Run the scenario-server + `agent-desktop` harness above in the `mac-ui` lane for typing a two-line prompt (Return makes a new line and the field grows), keyboard dispatch with a task-row and Needs you assertion on Home, tab closing, inline Add account, and Settings navigation. No native UI harness may run directly on the owner's screen.
