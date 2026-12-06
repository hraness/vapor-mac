# Vapor for macOS (`vapor-mac`) — Agent Instructions

## Native macOS UI & Performance Standard

- **Always use custom Rex-native UI components**: Never use stock macOS `Menu`, `NSMenu`, `NSPopover`, `Picker`, `NSPopUpButton`, `.contextMenu`, or stock Aqua toggles/buttons/chrome in Vapor menu bar or Mac app surfaces. Use `VaporMenuTrigger` + `VaporOverlayCoordinator` (with full `Esc` / `↑` / `↓` / `Return` keyboard navigation and auto-flipping root overlay positioning), `VaporMiniSegmented`, `VaporToggleStyle`, and `VaporActionButtonStyle`.
- **GPU-composited 120Hz smooth scrolling**: Never use raw SwiftUI `ScrollView` for main content lists or subpages. Use `VaporSmoothScrollView` (layer-backed `NSScrollView` + `VaporGPUClipView` with `layerContentsRedrawPolicy = .onSetNeedsDisplay` and custom matte `VaporOverlayScroller`) so scrolling feels buttery smooth and instantaneous like Zed.
- **Always release & auto-update**: After merging user-facing changes to `main`, bump `VaporMacVersion.current` + `buildNumber` in `Sources/VaporMacCore/Models.swift`, push the matching `vX.Y.Z` tag so GitHub Actions publishes the signed Sparkle release, AND immediately bundle (`scripts/bundle-app.sh`), install to `/Applications/Vapor.app`, and relaunch `Vapor.app` locally for an instant dev loop.
- **Bundled browser compatibility**: Package a separately admitted, signed and verified stable VaporBrowser at the version pinned in `Resources/Builtins/browser-release.json`, which keeps the authenticated page visible when control returns. Pass the exact artifact with `--browser-app PATH`; default discovered helpers and explicit paths both pass `scripts/verify-browser-helper.py` before the existing output is replaced. This compatibility guard retains the existing signing/verification path and does not replace artifact provenance or live qualification. `scripts/verify-repo.sh` includes bounded guard regressions.
- **Hosted Browser admission**: The release workflow calls `scripts/release-bundle-app.sh`. It stages only the exact stable release in `Resources/Builtins/browser-release.json`, verifying the tag's source commit, asset ID, GitHub digest, release checksums, extracted app version/build, Developer ID team, stapled notarization and Gatekeeper acceptance before the parent bundle can be replaced. Pin updates require independently admitted canonical release evidence; never use `/latest` or a local helper to satisfy hosted release admission. The staging regression tests and offline pin check are part of `scripts/verify-repo.sh`.
- **Preserve admitted helper bytes**: The release wrapper passes `--preserve-browser-signature`. The bundler verifies and copies that Browser without re-signing its executable or nested frameworks; it still signs the parent, parent Sparkle framework and other helpers inside out. `scripts/verify-embedded-browser.py` then compares every file, mode and symbolic-link target against the admitted source. Qualification of the final parent artifact must repeat that comparison after download.

## Releases

- A release is a version bump on `main`: `Sources/VaporMacCore/Models.swift` (`appVersion`, `buildNumber`), `ios/project.yml` (`MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`) and a `## X.Y.Z` entry in `CHANGELOG.md`. `scripts/verify-repo.sh` fails if the iOS and Mac versions differ.
- Push the `vX.Y.Z` tag on the merged commit. `.github/workflows/release.yml` calls the shared `vaportown/.github` workflow at a pinned SHA; it signs, notarizes, publishes an immutable GitHub release and the Sparkle appcast. Bump that SHA through a reviewed PR, never back to `@main`.
- The bundled browser comes only from `Resources/Builtins/browser-release.json`. To move it, update the pin (version, source commit, asset digest) and `LocalBrowserDiscovery.pinnedVersion` together; `scripts/stage-browser-release.py` admits the release and `scripts/verify-embedded-browser.py` checks the shipped bytes.
- After the release run passes, install the zip to `/Applications`, relaunch, and check codesign, Gatekeeper and `vapor doctor`.

Apple targets use SwiftPM 6.2+ package traits to link only FluidAudio speech recognition. The Foundation-only client remains available to the Swift 6.0 Linux CI image through its versioned manifest.

The iOS release target can be linked for real arm64 devices without installing on one. Run `bash scripts/check-ios.sh Release device` on the `mac-native` lane to validate the device SDK slice, Metal kernels, third-party notices and production APNs configuration. Use `bash scripts/check-ios.sh Debug` for the simulator app consumed by journeys.

## Architecture & Linux-First CI

- **`VaporMacCore`** (`Sources/VaporMacCore/`) is UI-free and Linux-compatible. On Apple platforms it links the generated Rust SDK and uses Keychain and CryptoKit for the paired device’s local approvals and encrypted offline views. All wire models, reducers, formatters, discovery helpers, and `FlightRecorder` live here and are tested on Linux CI (`swift test --filter VaporMacCoreTests`) alongside `budgets.json` latency/duration gates.
- **`VaporApp`** (`Sources/VaporApp/`) is the thin macOS 14+ SwiftUI + AppKit menu bar shell (`#if os(macOS)`). Always verify macOS builds with:
  ```bash
  swift build --disable-sandbox -Xswiftc -warnings-as-errors
  ```
- Run `ci-cost-lint` before opening a PR on public repositories:
  ```bash
  gh api repos/vaportown/.github/contents/scripts/ci-cost-lint.py --jq .content | base64 -d > "$TMPDIR/ci-cost-lint.py"
  uv run --offline --with pyyaml python3 "$TMPDIR/ci-cost-lint.py" . --visibility public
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

## README and site screenshots

- `docs/images/*.png` are rendered by the app's own SwiftUI views with synthetic state (`Sources/VaporApp/MarketingRenderer.swift`, `Vapor --render-marketing <dir>`). No window opens and no daemon is contacted.
- After a change to the menu's look or layout, regenerate them with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer host-run --lane=mac-native --mode=heavy --label=vapor-mac-screens -- bash scripts/render-marketing.sh`, look at each image, and commit them with the change. vapor.town serves copies from `apps/web/public/product/app-*.webp` in vaportown/vaportown; update those too.
- Keep the sample data plausible and free of real names, accounts and paths. Keep README claims to what ships: sending tasks needs Rex, Antigravity sessions do not switch at a limit, and a Claude reset needs the separate helper.

## Home View Journeys

Cloud client changes require the real Worker golden fixture in `Tests/VaporMacCoreTests/Fixtures/cloud-contract-v1.json` to match vaportown byte for byte. Run `swift test` on macOS for the native auth-race and subprocess cancellation tests as well as core tests. `bash scripts/check-ios.sh` and `bash scripts/check-ios.sh Release` verify generated APNs configuration and both companion builds. No test may use a real token or provider account.

The offscreen `cloud-host-and-auth-recovery` journey renders real Mac views with synthetic host, subscription and device-approval state. Replay it with the pinned `ra walk` command below in the `mac-ui` lane. It checks layout and state projection; the actual Worker integration and Swift network tests cover protocol behavior. Signed iOS distribution and real APNs delivery need separate live evidence.

Cloud fixtures use an injected cloud connection mode with a fixture token while retaining a saved local endpoint. Initialization still overrides the local endpoint to skip Keychain, disables lifecycle connections, and injects no-op service/auth writers. Inspect both disconnected and subscription-gated checkpoints: they must offer Cloud Relay retry/sign-in/upgrade recovery without starting or installing the local daemon. `CloudRecoveryTests` verify billing recheck and subscription recovery with mocked HTTP.

Start with the pinned journey map:

```bash
bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra map
```

Replay the real SwiftUI Home views with synthetic state and inspect every checkpoint:

```bash
host-run --lane=mac-ui --mode=heavy --label=vapor-home-journey --artifacts=.ra/walks -- bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk home-accounts-and-tasks
host-run --lane=mac-ui --mode=heavy --label=vapor-home-recovery --artifacts=.ra/walks -- bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk home-daemon-recovery
host-run --lane=mac-ui --mode=heavy --label=vapor-browser-journey --artifacts=.ra/walks -- bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk browser-open-and-recovery
host-run --lane=mac-ui --mode=heavy --label=vapor-project-picker --artifacts=.ra/walks -- bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk project-picker
host-run --lane=mac-ui --mode=heavy --label=vapor-needs-you --artifacts=.ra/walks -- bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk needs-you-badge
host-run --lane=mac-ui --mode=heavy --label=vapor-compose --artifacts=.ra/walks -- bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk compose-a-prompt
host-run --lane=mac-ui --mode=heavy --label=vapor-main-window --artifacts=.ra/walks -- bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk main-window-sessions
```

The `main-window-sessions` journey draws the main window (`Sources/VaporApp/MainWindow/`) at its default and minimum sizes with synthetic sessions, and once as the real `NSWindow` with its title bar. `42-main-window-chrome.txt` beside that image records the measured title bar height and which view a click in the title strip reaches: the app's controls must be `content:` and the empty strip `content:DragView`. `SessionBrowserTests` (filter, selection, facts) and `MainWindowKeysTests` (which key means what, and when a text field keeps it) run on Linux. To open the window in the scenario harness, launch with `VAPOR_MAC_MAIN_WINDOW=1`.

`scripts/smoke-main-window.sh` opens the real window against the scenario server for a few seconds, has the app draw itself (title bar and window buttons included) to `main-window.png`, checks the facts it wrote beside it (visible, key, regular activation policy, app menu, connected, sessions listed) and quits. On its own it sends no clicks or keys. It needs no Accessibility grant, but it does put a window on screen, so it runs in the `mac-ui` lane:

```bash
SCENARIO=active-workspace host-run --lane=mac-ui --label=vapor-main-window-smoke --artifacts=dist/main-window-smoke -- bash scripts/smoke-main-window.sh
```

Give it `SCRIPT=steps.json` and the app then drives its own window (`Sources/VaporApp/MainWindow/MainWindowDriver.swift`): it posts real key and mouse events to itself, so the key monitor, the app menu's key equivalents, text fields and buttons all run as they do for a person, still with no Accessibility grant. Steps are `{"key": "down"}` (`up`, `return`, `escape`, `delete`, `tab` or one character, with `"cmd"`, `"shift"`, `"option"`), `{"type": "text"}`, `{"click": [x, y]}` (`"count": 2`, `"right": true`), `{"hover": [x, y]}`, `{"wait": 0.4}` and `{"shot": "name"}`; points are from the top-left of the window's content, a shot's pixels divided by two. After every step it appends the window's state to `steps.json` (pane, selection, filter, rename draft, first responder, open menu, notice, whether the app is active and in front), and `focus-log.json` lists the sessions the app asked the mock daemon to bring forward in Rex. Elements cannot be found by accessibility identifier from inside the process: SwiftUI builds no accessibility tree until an assistive client attaches. Use this to reproduce a keyboard or focus bug before fixing it and to show the fix; the mock daemon also answers rename, `GET /v1/plugins` and `POST /v1/plugins/reload`.

These journeys require macOS and render offscreen with activation prohibited. They inspect the Needs you, Working and Ready sections, long project labels, many sessions with a multiline composer, attachment chips, finished-only history, the searchable project picker with worktrees, the menu bar count badge, and daemon-offline recovery affordances; they do not exercise network or click behavior. Run the scenario-server + `agent-desktop` harness above in the `mac-ui` lane for typing a two-line prompt (Return makes a new line and the field grows), keyboard dispatch with a task-row and Needs you assertion on Home, tab closing, inline Add account, and Settings navigation. No native UI harness may run directly on the owner's screen.

The browser journey uses the real Home view with synthetic existing tabs, an empty browser, stopped/missing installation states and a recoverable error. The persistent **Open VaporBrowser** action remains available when vapord is offline; clicking a tab row shows that specific tab. `BrowserOpenTests` exercise typed `listTabs` → `openTab` (only when empty) → `showWindow` RPC, service-start failure, installer recovery and repeated-click protection using a mock URLSession and injected process callbacks. Run headless native tests with full Xcode selected: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --disable-sandbox` under `host-run --lane=mac-native --mode=heavy`. The journey requires the `mac-ui` lane even though its windows are never ordered onscreen; do not add `--local` to bypass placement.

## iOS View Journey

Replay the real companion screens with Debug-only synthetic state through the required UI lane:

```bash
host-run --lane=mac-ui --mode=heavy --label=vapor-ios-journey --artifacts=.ra/walks -- bunx --package https://github.com/vaportown/ra/releases/download/v0.4.1/hraness-ra-0.4.1.tgz ra walk ios-cloud-state-recovery
```

The dedicated runner needs Xcode, XcodeGen and an available iOS simulator runtime. The script creates a fresh owned simulator, verifies app-exported projection assertions before each screenshot, then terminates the app and shuts down/deletes only that simulator. It fails outside a `mac-ui` lease. Preview initialization skips Keychain and lifecycle networking, blocks accidental HTTP, disables interaction and never requests APNs permissions. The checkpoints cover onboarding, selected-host tasks, compact session detail, quotas and subscription/login recovery; they are layout/state evidence, not a real auth interaction or live APNs qualification. Inspect every PNG and `runner.json` cleanup evidence. Never add `--local` to bypass placement.

The offline Forum checkpoints use a fixture SQLite database in the fresh simulator. The real application queues a post, terminates, then reopens the thread with its original body and both pending operations.

The New Task checkpoints open the real composer on a clean simulator, check that dictation is ready with the microphone idle, then focus the UIKit editor and verify the visible keyboard strip. The empty prompt cannot dispatch.


The visible scroll timing test uses 100 synthetic sessions in the real compact Mac window. Run it on the scheduled display with `host-run --lane=mac-ui --mode=heavy --label=vapor-scroll-timing --artifacts=dist/scroll-performance.json -- env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer VAPOR_SCROLL_RECEIPT=dist/scroll-performance.json swift test -c release --filter DisplayScrollTests`. It measures main-thread display-link callback intervals during actual scrolling. The receipt records the display’s maximum refresh rate, how far the content scrolled, visibility and timing samples. Runners with a lower refresh rate write the detected value and skip the measurement.
