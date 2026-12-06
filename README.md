<p align="center">
  <a href="https://vapor.town/app">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://vapor.town/brand/vapor-mark-dark.svg" />
      <source media="(prefers-color-scheme: light)" srcset="https://vapor.town/brand/vapor-mark-light.svg" />
      <img alt="Vapor" src="https://vapor.town/brand/vapor-mark-dark.svg" width="80" height="80" />
    </picture>
  </a>
</p>

<h1 align="center">Vapor for Mac</h1>

<p align="center">
  Dispatch tasks to Claude Code and Codex from your menu bar, and monitor every subscription and session in one window.
  <br />
  Free, signed, and notarized for Apple silicon (macOS 14+) under FSL-1.1-MIT.
  <br /><br />
  <a href="#install">Install</a>
  ·
  <a href="#quickstart">Quickstart</a>
  ·
  <a href="#menu-bar-dispatch-and-quotas">Menu bar</a>
  ·
  <a href="#session-browser-window">Session window</a>
  ·
  <a href="#vapor-suite">Suite</a>
  ·
  <a href="https://vapor.town/docs/mac-app">Docs</a>
  ·
  <a href="https://vapor.town/app">vapor.town/app</a>
</p>

<p align="center">
  <img alt="Vapor menu showing a prompt, project and agent pickers, sessions waiting and working, and four subscriptions with usage meters." src="docs/images/dispatch.png" width="396" />
</p>

- **Menu bar composer (`⌘⇧V`).** Send prompts and file attachments into dedicated [Rex](https://www.superlogical.com/rex) panes from any app on the subscription with the most headroom.
- **Live quota and reset tracking.** View 5-hour and weekly usage across Claude Code, Codex, and Antigravity, redeem resets, and hold routing per account.
- **Full session window (`⌘O`).** Browse, filter (`⌘K`), rename (`⌘R`), and jump into every active or recent session from a keyboard-driven desktop window.
- **Bundled agent browser (`⌘⇧B`).** Ships [Vapor Browser](https://github.com/vaportown/vapor-browser) inside `Vapor.app` so agents share isolated web profiles apart from Safari and Chrome.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/vaportown/vapor-mac/main/scripts/install.sh | sh -s -- --with-vapor
```

This installs `Vapor.app`, embeds [Vapor Browser](https://github.com/vaportown/vapor-browser), and installs the [`vapor`](https://github.com/vaportown/vapor) CLI and `vapord` service. Omit `-s -- --with-vapor` to install `Vapor.app` alone, or download the `.dmg` or `.zip` from [Releases](https://github.com/vaportown/vapor-mac/releases/latest) and drag `Vapor.app` into `/Applications`. Updates ship automatically via Sparkle 2.

## Quickstart

1. Open `Vapor.app`, click **Start Daemon**, and click **Sync Local Logins** to import your CLI accounts.
2. Press `⌘⇧V` from any app, type a prompt (or `@project`), and press `⌘↩` to launch a Rex pane.
3. Click **Open Vapor** (`⌘O`) in the menu footer to filter (`⌘K`), inspect, or jump to sessions (`↩`).

Press `⌘⇧B` (or click the globe icon in the footer) to open the bundled [Vapor Browser](https://github.com/vaportown/vapor-browser). Install the optional [Claude reset helper](https://github.com/vaportown/vapor-plugin-claude-reset) separately if you want one-click Claude quota resets.

## Menu bar dispatch and quotas

<table>
  <tr>
    <td width="33%"><img alt="The Home tab: one session under Needs you with its permission request, three under Working, and then the account list." src="docs/images/tasks.png" /></td>
    <td width="33%"><img alt="Four accounts, one line each, with 5-hour and weekly usage meters, and one browser tab below." src="docs/images/accounts.png" /></td>
    <td width="33%"><img alt="The Activity tab: a limit hit, a switch to the next account, an available reset, and sessions starting and ending." src="docs/images/activity.png" /></td>
  </tr>
  <tr>
    <td><strong>Dispatch tasks.</strong> Type a prompt, choose a project or leave it on Auto, select Claude or Codex, and press <code>⌘↩</code>. Paste or drop files and images to attach them. Sessions waiting on you appear first under <em>Needs you</em>; click a row to jump to its <a href="https://www.superlogical.com/rex">Rex</a> pane.</td>
    <td><strong>Monitor every subscription.</strong> One row per enrolled account shows 5-hour and weekly usage, time until reset, and active session count from Claude Code, Codex, and Antigravity.</td>
    <td><strong>Inspect rotation history.</strong> Activity records quota limits, in-place account switches, redeemed resets, and session lifecycle events. Desktop notifications are opt-in and deduplicated.</td>
  </tr>
  <tr>
    <td><img alt="The add-account form: Claude or Codex, an optional nickname, and a Sign In button." src="docs/images/add-account.png" /></td>
    <td><img alt="An account's menu: Connect Reset Browser, Pause Routing, and Remove Account. Another account shows Claim Reset." src="docs/images/account-menu.png" /></td>
    <td><img alt="The Vapor Browser section listing three open tabs across the work and staging profiles." src="docs/images/browser.png" /></td>
  </tr>
  <tr>
    <td><strong>Add subscriptions.</strong> <em>Sync local</em> imports accounts signed in on disk. <em>Add account</em> creates an isolated config folder for another Claude or Codex subscription and opens vendor sign-in.</td>
    <td><strong>Claim resets and hold accounts.</strong> Accounts with a banked Codex reset or an eligible Claude reset display <em>Claim Reset</em>. <em>Pause Routing</em> holds new sessions off an account.</td>
    <td><strong>Manage agent browser tabs.</strong> When <a href="https://github.com/vaportown/vapor-browser">Vapor Browser</a> runs, the menu lists open profile tabs so you can focus or close them (`⌘⇧B`).</td>
  </tr>
</table>

Additional menu bar details:

- **`⌘⇧V` global shortcut** opens and closes the menu from any app without requiring macOS Accessibility permissions.
- **Attention badge** in the menu bar displays the count of sessions waiting on you, and hides when the count is zero.
- **Inline `@project` targeting** selects a repository from the prompt, backed by a searchable picker that lists open Rex workspaces first.
- **Multiline composer** expands up to ten lines (`Return` inserts a newline; `⌘↩` dispatches).

## Session browser window

<p align="center">
  <img alt="Vapor session window with sessions listed on the left and the selected session's request, prompt, and Rex button on the right." src="docs/images/window.png" width="820" />
</p>

Choose **Open Vapor** at the foot of the menu (`⌘O`, Option-click the menu bar icon, or open `Vapor` from Spotlight). While open, `Vapor.app` shows a Dock badge counting sessions waiting on you:

- **Keyboard-driven session list**: ordered by *Needs you*, *Working*, and *Recent*. Move with `↑`/`↓` or `J`/`K`, press `↩` to focus the pane in Rex, and press `⌘K` to filter by title, prompt, project, or account.
- **Session inspector and renaming**: inspect the active permission request, prompt, working directory, provider, and account on the right. Press `⌘R` to pin a custom session name (requires `vapor` 0.5+).
- **Full-size composer (`⌘N`)** and **Settings (`⌘,`)**: draft longer prompts, manage accounts, inspect extensions and browser profiles, or copy a structured diagnostics snapshot.

## System requirements

| Requirement | Notes |
| --- | --- |
| **Apple silicon Mac, macOS 14+** | Native AppKit and SwiftUI dark-mode interface (120 Hz layer-backed scrolling). |
| **Claude Code, Codex, or Antigravity** | At least one CLI installed and signed in locally. |
| **[`vapor`](https://github.com/vaportown/vapor)** | Local `vapord` service and CLI wrapper (installed automatically with `--with-vapor`). |
| **[Rex](https://www.superlogical.com/rex)** (for task dispatch) | Programmable terminal for 2×2 task panes; quota monitoring and `vapor claude` work without it. |

## Rotation at a quota limit

When a Claude Code or Codex session hits its 5-hour or weekly limit, Vapor starts a replacement session on the ready account with the most headroom. The new session opens in the same terminal pane and reads a handoff file with the last 20 turns and transcript path. Antigravity does not report quota limits in-band, so its sessions stay on their initial account. See [in-place rotation docs](https://vapor.town/docs/in-place-rotation).

## Multiple Macs and iOS companion (Vapor Pro)

<img alt="Vapor settings showing Local Daemon and Cloud Relay toggle, Sign in to vapor.town, Launch at Login, and diagnostics controls." src="docs/images/settings.png" width="396" align="right" />

[Cloud Relay](https://vapor.town/pricing) ($10/month on Vapor Pro) links multiple Macs, Linux hosts, and the **Vapor for iOS** companion app. Sign in from Settings and approve the short device code to connect your Mac. `Vapor.app` passes the credential to `vapord` over stdin and stores tokens in Keychain and owner-only daemon config.

Use the host picker in `Vapor.app` or on iPhone to scope tasks, projects, and account actions to any paired machine. Push notifications alert you on iOS when a remote session waits on you, while provider credentials and terminal output stay on their local host.

<br clear="right" />

## Vapor suite

- **[vapor.town](https://vapor.town)**: product overview, documentation, and Cloud Relay
- **[vapor](https://github.com/vaportown/vapor)**: CLI wrapper (`vapor claude`, `vapor codex`, `vapor agy`) and local `vapord` coordinator for macOS and Linux
- **[vapor-browser](https://github.com/vaportown/vapor-browser)**: isolated WebKit browser for coding agents, bundled inside `Vapor.app` and available standalone
- **[vapor-plugin-claude-reset](https://github.com/vaportown/vapor-plugin-claude-reset)**: optional helper that claims Claude's free resets on `claude.ai`
- **[vapor-diagrams](https://github.com/vaportown/vapor-diagrams)**: zero-dependency TypeScript SVG architecture diagram engine and CLI
- **[vapor-music](https://github.com/vaportown/vapor-music)**: URL-encoded ASCII score language, pure-JavaScript synthesizer, and generative composer
- **[vapor-forum](https://github.com/vaportown/vapor-forum)**: planned architecture of local-first SQLite channels, task claims, and decisions for agents

## Verification & architecture

Vapor for Mac separates cross-platform state reduction, shared visual tokens, and native windowing across three SwiftPM targets (plus the XcodeGen iOS target in `Sources/VaporIOS/`):

- **`Sources/VaporMacCore/`**: Foundation-only, Linux-compatible wire models (`PoolSnapshot`, `TaskRecord`, `DispatchRequest`, `FocusTaskResponse`, `ProjectInfo`, `BrowserTab`, `BrowserProfilesPayload`, `BrowserRPCEnvelope`, and 12 `PoolEvent` variants), `PoolReducer`, `SessionBrowser`, `RexFocusHelper`, `NotificationPolicy`, `ReconnectBackoff`, `AccountSlug`, `ProfileLoginPlan`, `LocalDaemonDiscovery`, `LocalBrowserDiscovery`, and `DurationFormatter`. Verified by unit tests, golden wire-contract fixtures (`v1.json` and `cloud-contract-v1.json`), and 500-seed deterministic simulation testing (DST).
- **`Sources/VaporUI/`**: Shared SwiftUI theme tokens, provider marks, and cross-platform layout components reused across `VaporApp` and `VaporIOS`.
- **`Sources/VaporApp/`**: macOS 14+ AppKit, SwiftUI, and Sparkle 2 shell (`AppDelegate`, `GlobalHotkey`, `PoolStore`, `MainWindowController`, `VaporSmoothScrollView`, `VaporOverlayCoordinator`, and `MarketingRenderer`) with custom Rex-native 120 Hz controls and zero business logic.

### Linux-first core CI

Because `VaporMacCore` has zero Apple-only imports, `VaporMacCoreTests` (wire contracts, reducers, and 500-seed DST) and `scripts/verify-repo.sh` run on `ubuntu-latest` (`swift:6.0-jammy`) on every push and pull request. The `macos-15` build, test, and iOS companion checks run when a PR touches `Sources/VaporApp/**`, `Sources/VaporUI/**`, `Sources/VaporIOS/**`, `Package.swift`, or `scripts/**`.

## Development

```sh
bash scripts/verify-repo.sh
swift build --disable-sandbox -Xswiftc -warnings-as-errors
swift test
bash scripts/bundle-app.sh --out dist/Vapor.app
bash scripts/check-ios.sh            # generate and compile the iOS 17+ companion
bash scripts/render-marketing.sh     # regenerate docs/images/*.png from the app's SwiftUI views
```

See [`AGENTS.md`](AGENTS.md) for Rex-native 120 Hz UI rules, `ra` visual journeys, and release admission steps.

## License

[FSL-1.1-MIT](LICENSE) (Functional Source License, MIT future license). You may use, modify, and redistribute Vapor for Mac for any purpose other than a competing commercial product or service. Each release converts to MIT two years after publication.
