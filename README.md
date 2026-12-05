<p align="center">
  <a href="https://vapor.town">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://vapor.town/brand/vapor-mark-dark.svg" />
      <source media="(prefers-color-scheme: light)" srcset="https://vapor.town/brand/vapor-mark-light.svg" />
      <img alt="Vapor" src="https://vapor.town/brand/vapor-mark-dark.svg" width="80" height="80" />
    </picture>
  </a>
</p>

<h1 align="center">Vapor for macOS</h1>

<p align="center">
  Native macOS 14+ menu bar companion for <a href="https://github.com/hraness/vapor">Vapor</a>.
  <br />
  Quick <code>⌘⇧V</code> Rex dispatch, live 5-hour &amp; weekly quota bars, one-click reset claims, and handoff notifications.
  <br />
  <a href="#about">About</a>
  ·
  <a href="#install">Install</a>
  ·
  <a href="#features">Features</a>
  ·
  <a href="https://vapor.town/docs/getting-started">Documentation</a>
  ·
  <a href="https://vapor.town">vapor.town</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/vapor-mac-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/vapor-mac-light.svg">
  <img alt="Vapor for macOS architecture" src="docs/vapor-mac-light.svg" width="100%">
</picture>

## About

`Vapor.app` is a lightweight native Swift menu bar companion for [`vapord`](https://github.com/hraness/vapor). Pair it with [Rex](https://www.superlogical.com/rex) to dispatch tasks from anywhere via `⌘⇧V`, or use it standalone to watch live quota windows, claim earned resets in one click, enroll isolated Claude and Codex profiles, and get notified on limit hits and session handoffs.

## Install

Install the latest signed, notarized `Vapor.app` (macOS 14+):

```sh
curl -fsSL https://raw.githubusercontent.com/hraness/vapor-mac/main/scripts/install.sh | sh
```

Or install both `Vapor.app` and the `vapor` + `vapord` CLI/daemon:

```sh
curl -fsSL https://raw.githubusercontent.com/hraness/vapor-mac/main/scripts/install.sh | sh -s -- --with-vapor
```

You can also download the `.dmg` or `.zip` directly from [GitHub Releases](https://github.com/hraness/vapor-mac/releases/latest) and drag `Vapor.app` into `/Applications`. Automatic updates are delivered via Sparkle 2 with Ed25519 signature verification.

## Features

- **`⌘⇧V` Quick Task Dispatch (Paired with Rex)** — Press `⌘⇧V` from any app (zero Accessibility permissions required) to open the panel, type a prompt, pick `[Auto / Project]` and `[Claude / Codex]`, and press `⌘↵` to dispatch into a self-organizing Rex session/window. Home keeps account quotas first and shows a compact blocked/working summary; **View work** jumps to detailed tasks below accounts. Click a task to jump straight to its Rex block, or press `Esc` to close. Completed history follows browser status.
- **Standalone Subscription & Quota Router** — Works with or without Rex. **Home** shows accounts with 5-hour and 7-day rolling quota bars, live reset countdowns (ticking while the panel is open), active lease counts, and one-click **Probe**, **Claim Reset**, **Hold / Unhold**, and **Remove** (with active-lease conflict confirmation). `vapord` events stream over WebSocket (`/v1/events`) with capped exponential reconnect backoff (`1s…30s`).
- **Vapor Browser Companion & 1-Click Install** — The **Vapor Browser** section on **Home** connects to local [`vapor-browser`](https://github.com/hraness/vapor-browser) (`127.0.0.1:7846`) on panel open to display running status, open tabs & persisted profile counts, 1-click tab closing, daemon start, or 1-click Terminal install.
- **Editorial Activity Log** — Switch to the **Activity** tab for a real-time, filterable (`All`, `Tasks`, `Pool`) timeline of task state transitions, session starts/ends, limit hits, earned resets, and account rotations.
- **Live Menu Bar Status** — Monochrome Euler Spiral (`欧拉烟`) template icon reflecting `vapord` connectivity and pool health (offline, healthy, or attention needed).
- **Zero-Prompt Isolated Profile Enrollment** — Add Claude (`CLAUDE_CONFIG_DIR`) or Codex (`CODEX_HOME`) accounts via self-deleting `.command` files opened in Terminal.app — zero AppleScript, zero TCC/Automation prompts, and no `.sheet()` dismissal when switching windows.
- **Smart macOS Notifications** — Cooldown-throttled, deduplicated alerts for limit hits, earned resets, and session handoffs, suppressed while the popover is already open. Clicking a notification opens the popover.
- **Local & Remote Daemons** — Connects to `http://127.0.0.1:7845` by default with one-click local daemon start, or point Settings at any remote `http://` / `https://` `vapord` endpoint.

## Architecture

Vapor for macOS is split into two SwiftPM targets:

- **`Sources/VaporMacCore/`** — Pure Foundation, cross-platform (`macOS` + `Linux`) wire models (`PoolSnapshot`, `TaskRecord`, `DispatchRequest`, `FocusTaskResponse`, `ProjectInfo`, `BrowserTab`, `BrowserProfilesPayload`, `BrowserRPCEnvelope`, 12 `PoolEvent` variants), deterministic `PoolReducer`, `RexFocusHelper`, `NotificationPolicy`, `ReconnectBackoff`, `AccountSlug`, `ProfileLoginPlan`, `LocalDaemonDiscovery`, `LocalBrowserDiscovery`, and `DurationFormatter`. Covered by unit tests, canonical Rust golden `v1.json` contract tests, and 500-seed deterministic simulation testing (DST).
- **`Sources/VaporApp/`** — Thin macOS AppKit + SwiftUI + Sparkle 2 shell (`AppDelegate`, `GlobalHotkey`, `PoolStore`, `PoolView`, `TasksView`, `ActivityView`, `AddAccountView`, `SettingsView`, `NotificationManager`, `TerminalLauncher`) with zero business logic and zero extra SwiftPM dependencies.

## Linux-First CI

Because `VaporMacCore` has zero Apple-only imports, `VaporMacCoreTests` (including wire contract tests and 500-seed DST) run on `ubuntu-latest` (`swift:6.0-jammy`) on every push and pull request. The `macos-15` compile job runs only when a PR touches `Sources/VaporApp/**`, `Package.swift`, or `scripts/**` (and on `main`), keeping CI fast and cost-disciplined.

## Development

Cloud Relay uses a Vapor Pro account on [vapor.town](https://vapor.town/pricing). In Settings, sign in and approve the short device code to connect the local Mac. The current Vapor CLI and daemon must be installed; the app passes the approved token through stdin, then configures and restarts the daemon. Tokens stay in Keychain and the daemon's owner-only configuration.

The host picker scopes tasks, projects and account actions to a specific Mac. Admission and session limits remain local to each host; this version does not provide a distributed quota ledger. Rex handles remote terminal access separately.

The iOS 17+ companion lives in `Sources/VaporIOS` and shares `VaporMacCore` and `VaporUI`. Generate and compile it with `bash scripts/check-ios.sh` (Xcode and XcodeGen required). Its APNs entitlement selects the matching development or production environment. A signed archive, App Store Connect app record and physical-device push verification are required for distribution; a simulator compile alone does not qualify live APNs delivery.

```sh
swift build
swift test
bash scripts/bundle-app.sh --out dist/Vapor.app
```

## License

[FSL-1.1-MIT](LICENSE) (Functional Source License, MIT future license). You may use, modify, and redistribute Vapor for macOS for any purpose other than a competing commercial product or service. Each release becomes available under MIT two years after it ships.
