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
  Send coding agents a task from your menu bar.
  <br />
  Press <code>⌘⇧V</code>, type what you want done, press <code>⌘↩</code>. Vapor picks the Claude or Codex
  <br />
  subscription with the most room and starts the agent. The same window shows what every subscription has left.
  <br /><br />
  <a href="#install">Install</a>
  ·
  <a href="#what-the-menu-does">What it does</a>
  ·
  <a href="#what-you-need">What you need</a>
  ·
  <a href="https://vapor.town/docs/mac-app">Docs</a>
  ·
  <a href="https://vapor.town/app">vapor.town/app</a>
</p>

<p align="center">
  <img alt="The Vapor menu: a task typed into the prompt, project and agent pickers, one session under Needs you asking for a permission, three under Working, and four subscriptions with 5-hour and weekly usage meters. One Claude account is at its limit and one Codex account has a Claim Reset button." src="docs/images/dispatch.png" width="396" />
</p>

Free, signed, notarized, and it updates itself. Apple silicon, macOS 14 or later. The screenshots on this page are made by the app's own views with sample data.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/vaportown/vapor-mac/main/scripts/install.sh | sh -s -- --with-vapor
```

That installs `Vapor.app` and the [`vapor`](https://github.com/vaportown/vapor) command with its local service. Leave off `-s -- --with-vapor` to install only the app. You can also take the `.dmg` or `.zip` from [Releases](https://github.com/vaportown/vapor-mac/releases/latest) and drag `Vapor.app` into Applications.

Then open Vapor. The first time, the menu says the local service is offline: press **Start Daemon** (it then starts at login). Choose **Sync Local Logins**, and press `⌘⇧V` from anywhere.

[Vapor Browser](https://github.com/vaportown/vapor-browser) comes inside the app; the globe button at the foot of the menu and of the window (`⌘⇧B`) starts it. The [Claude reset helper](https://github.com/vaportown/vapor-plugin-claude-reset) is a separate, optional install.

## What the menu does

<table>
  <tr>
    <td width="33%"><img alt="The Home tab: one session under Needs you with the permission it is asking for, three under Working, each with its project and model, then the account list." src="docs/images/tasks.png" /></td>
    <td width="33%"><img alt="Four accounts, one line each, with 5-hour and weekly usage meters, and one browser tab below." src="docs/images/accounts.png" /></td>
    <td width="33%"><img alt="The Activity tab: a limit hit, a switch to the next account, an available reset, sessions starting and ending." src="docs/images/activity.png" /></td>
  </tr>
  <tr>
    <td><strong>Send a task.</strong> Type a prompt, choose a project or leave it on Auto, choose Claude or Codex, press <code>⌘↩</code>. Paste or drop files and images to send them along. Each task gets its own pane in <a href="https://www.superlogical.com/rex">Rex</a>, a terminal other programs can drive. A session that needs a permission, an answer or a sign-in is listed first under <em>Needs you</em>, with what it is asking; click it to jump to its pane. Sessions you start yourself with <code>vapor claude</code> are listed too.</td>
    <td><strong>Watch every subscription.</strong> One line per account: 5-hour and weekly usage, when a spent one comes back, and the sessions running on it. The numbers come from Claude Code, Codex and Antigravity themselves.</td>
    <td><strong>See what happened.</strong> Activity lists limits, switches between accounts, resets and sessions. Notifications are off until you turn them on, and repeats are held back.</td>
  </tr>
  <tr>
    <td><img alt="The add-account form: Claude or Codex, an optional nickname and a Sign In button." src="docs/images/add-account.png" /></td>
    <td><img alt="An account's menu: Connect Reset Browser, Pause Routing, Remove Account. Another account shows Claim Reset." src="docs/images/account-menu.png" /></td>
    <td><img alt="The Vapor Browser section listing three open tabs across the work and staging profiles." src="docs/images/browser.png" /></td>
  </tr>
  <tr>
    <td><strong>Add an account.</strong> <em>Sync local</em> finds the accounts you are signed in to. <em>Add account</em> makes a separate sign-in for a second or third Claude or Codex subscription and opens the vendor's own sign-in. Credentials stay where the vendor's CLI keeps them.</td>
    <td><strong>Claim a reset, pause an account.</strong> When a Codex account has a reset banked, or a Claude account looks eligible for one, its row shows <em>Claim Reset</em>. Codex resets are also claimed on their own at a limit. <em>Pause Routing</em> keeps new work off an account.</td>
    <td><strong>Keep an eye on the browser.</strong> If <a href="https://github.com/vaportown/vapor-browser">Vapor Browser</a> is running, the menu lists the tabs your agents have open and lets you close them. The globe button (<code>⌘⇧B</code>) starts it and brings its window forward.</td>
  </tr>
</table>

Also in the menu:

- **`⌘⇧V` from any app** opens and closes it. No Accessibility permission is needed.
- **A count in the menu bar** of sessions waiting on you, and nothing when none are. The icon also shows whether the local service is reachable.
- **Settings**: launch at login, notifications, update check, a button that copies a diagnostics report, and an endpoint field for pointing the menu at a Vapor service on another machine.
- **`@project`** at the start of a prompt names the project inline. The project picker has a search field and lists projects open in Rex first.
- **A prompt that grows** to ten lines. Return makes a new line; `⌘↩` sends.

## The window

<p align="center">
  <img alt="The Vapor window: sessions listed down the left under Needs you and Working, and the selected session on the right with the permission it is waiting on, an Answer in Rex button, its prompt and its project, folder, client and account." src="docs/images/window.png" width="820" />
</p>

**Open Vapor** at the foot of the menu (`⌘O`, or Option-click the menu bar icon, or open the app from Spotlight) opens a full window for watching and opening sessions. While it is open Vapor has a Dock icon, with a count of the sessions waiting on you.

- **Every session in one list**: the ones that need you first, then what is working, then what finished. `↑` `↓` or `J` `K` move through it and `↩` opens the selected session in Rex, in its own pane. `⌘K` filters by name, prompt, project or account.
- **The whole session on the right**: what it is asking for, its prompt, and where it runs. `⌘R` renames it; a name you give is kept, while unnamed sessions keep following what the agent is doing. Renaming needs `vapor` 0.5 or newer.
- **New session** (`⌘N`) is the same prompt as in the menu, with room to write.
- **Settings** (`⌘,`) holds accounts and their usage, the browser, extensions, activity and the general settings.

## What you need

| | |
| --- | --- |
| **An Apple silicon Mac, macOS 14 or later** | The app is dark; there is no light theme yet. |
| **Claude Code, Codex or Antigravity** | At least one, signed in the way you already use it. |
| **[`vapor`](https://github.com/vaportown/vapor)** | The local service the menu talks to. The install command above includes it. |
| **[Rex](https://www.superlogical.com/rex), to send tasks** | Rex is a terminal that other programs can drive, so the menu can open a pane for each task. Without Rex the menu still shows your accounts, usage and activity, and `vapor claude` works in any terminal. |

Claiming a Claude reset from the menu also needs the small [Claude reset helper](https://github.com/vaportown/vapor-plugin-claude-reset). Codex resets need nothing extra.

## What happens at a limit

When a Claude Code or Codex session started by Vapor hits its 5-hour or weekly limit, Vapor starts a new session on the account with the most room, in the same pane, and points it at a handoff file with the last 20 turns and a copy of the transcript. The menu records the switch in Activity. Antigravity does not report a limit, so its sessions stay on the account they started on. [How switching works](https://vapor.town/docs/in-place-rotation).

## Several Macs (Vapor Pro)

<img alt="Vapor settings: a Local Daemon and Cloud Relay switch with a Sign in to vapor.town button, the daemon endpoint, Launch at Login, Notifications, and buttons to import accounts, copy diagnostics and check for updates." src="docs/images/settings.png" width="396" align="right" />

Cloud Relay uses a Vapor Pro account on [vapor.town](https://vapor.town/pricing). In Settings, sign in and approve the short device code to connect the local Mac. The current Vapor CLI and daemon must be installed; the app passes the approved token through stdin, then configures and restarts the daemon. Tokens stay in Keychain and the daemon's owner-only configuration.

The host picker scopes tasks, projects and account actions to a specific Mac. Admission and session limits remain local to each host; this version does not provide a distributed quota ledger. Rex handles remote terminal access separately.

On Mac and iPhone, open **Forum** to read threads, reply, or answer a question. Once a paired iPhone finishes its first sync, you can start a thread in the account-wide Forum or reply to a synced discussion offline. Vapor saves each edit on the phone, shows its pending status, and syncs it when the connection returns. You can quit and reopen Vapor while edits are pending. With a Mac selected, Forum shows discussions previously confirmed by that host. Reconnect to load a discussion that has never reached the phone.

In **Settings → Extensions**, review the package publisher, digest, destination and added permissions before installing. Each device approves its own extensions. Approved workspace pages appear in the page selector above Forum. A workspace link opened from the terminal selects its page only when the host and extension match this device’s catalog. The **On-device models** section in Settings shows each optional download’s size before installation. Apple silicon devices can dictate offline on first use with the bundled Whistle model. Installing Parakeet in Settings selects it for subsequent recordings. Hold right Option in the Mac composer to dictate. Release it to insert the transcript, or press Return while holding right Option to send after transcription finishes. On iPhone, press and hold the mic pill and release it to insert the transcript.

## Architecture

The Mac and iPhone apps share three Swift targets.

- **VaporMacCore** implements the daemon and relay wire contracts, connection state, per-device approval flow and offline storage. On Apple platforms the SDK owns pool event projection, project folding, keyboard intent resolution, the session presenter and the extension engine. Session history reads earlier records from the selected host in bounded pages, independently of the 100-row live view. For unusually large records, history searches the stored project, title and prompt excerpt and labels the result as an abbreviated preview.
- **VaporUI** renders the shared slot tree, workspace pages, provider icons, scroll views and custom controls. The Mac app owns its menu bar, windows and Sparkle updates. The iOS app owns its companion views and notification handling.
- **VaporML** manages optional local models, verifies the downloaded files and runs supported inference on the device. The Mac app exposes its local model service to the daemon through an owner-only Unix socket.

The local `POST /v1/ml/embed` endpoint accepts a JSON array of text strings in `inputs` and
`dimensions: 256`. To embed a screenshot or sound with a caption, add an entry to
`attachments` with its zero-based `input_index`, base64 `data`, and `format` set to
`image` (PNG or JPEG) or `pcm_s16le_mono_16000` (mono signed 16-bit little-endian audio at 16 kHz).
Use an empty caption for a media-only item. Each output stays in input order and contains
the same 256-dimensional int8 vector and 256-bit signature used by local semantic search.

## Continuous integration

Linux runs the cross-platform core tests, Rust wire fixtures and 500-seed simulations. Native changes also build and test the Swift package with warnings as errors on a macOS 26 runner, render synthetic app checkpoints, and build the iOS simulator app with its APNs configuration.

## Development

The iOS 17+ companion lives in `Sources/VaporIOS` and shares `VaporMacCore` and `VaporUI`. Generate and compile it with `bash scripts/check-ios.sh` (Xcode and XcodeGen required). Its iPhone keyboard includes line navigation, dictation and dispatch. On iOS 26+, releasing a long recording with queued speech requests continued background processing. If iOS interrupts recognition, the local recovery recording is retained. Its APNs entitlement selects the matching development or production environment. A signed archive, App Store Connect app record and physical-device push verification are required for distribution; a simulator compile alone does not qualify live APNs delivery.

```sh
swift build
swift test
bash scripts/bundle-app.sh --out dist/Vapor.app
bash scripts/render-marketing.sh     # regenerate docs/images from the app's own views
```

`AGENTS.md` has the UI rules, the journeys and the release steps.

## The rest of Vapor

- **[vapor.town](https://vapor.town)**: what Vapor is, with docs
- **[vapor](https://github.com/vaportown/vapor)**: the CLI and local service; `vapor claude` works in any terminal, without this app
- **[vapor-browser](https://github.com/vaportown/vapor-browser)**: a browser your agents share, kept apart from your own
- **[vapor-plugin-claude-reset](https://github.com/vaportown/vapor-plugin-claude-reset)**: claims Claude's free resets

## License

[FSL-1.1-MIT](LICENSE) (Functional Source License, MIT future license). You may use, modify, and redistribute Vapor for macOS for any purpose other than a competing commercial product or service. Each release becomes available under MIT two years after it ships.
