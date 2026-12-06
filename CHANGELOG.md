# Changelog

All notable changes to Vapor for macOS will be documented in this file.

## 0.11.0

- Browse sessions in a single column down to 360 points wide. Open a row to read its details and use Back to return to the list.
- Read Forum threads, reply and answer owner questions on Mac and iOS. The paired iPhone remembers its last confirmed sessions and threads offline. Posting requires a connection to its host.
- Dictate offline on Apple silicon using the bundled Whistle model, or download Parakeet in Settings. Hold the mic on iPhone, or hold right Option on Mac and press Return during the hold to send the finished transcript. Other optional local models show their download sizes before installation.
- Review the publisher, package digest and new permissions before installing an extension on the selected Mac or this device. Approved extensions can add workspace pages, customize session rows and offer editable draft transformations.

## 0.10.1

- **Bundle Vapor Browser `v0.4.4`** — Replaces `v0.4.3` with the hardened `v0.4.4` browser helper (admitted by source commit, SHA-256, Developer ID signature and notarization). Web pages can no longer send a tab to `file:` or `data:` URLs, minimized and handoff windows are protected from idle/memory cleanup, ⌘Q hides browser windows instead of stopping the daemon, failed `open` calls close their tab instead of leaving a blank entry, screenshots are written only on the client side, and the embedded copy keeps Sparkle disabled so the parent app's code signature stays intact. Run `vapor-browser service install` once (or log out and back in) if an older daemon is still running.

## 0.10.0

- **A main window.** Vapor is now also an app with a window: every session down the left in Needs you, Working, Ready and Recent order, and the selected one on the right with its request, its whole prompt, where it runs and one button into its pane in Rex. Open it with **Open Vapor** in the panel footer, Command-O in the panel, an Option-click on the menu bar icon, or by opening Vapor again from Finder, Spotlight or the Dock. While the window is open Vapor has a Dock icon and a menu bar; close it and Vapor is a menu bar app again.
- **Keyboard first.** Arrow keys or J and K browse, Return opens the session in Rex, Command-K (or /) filters by name, prompt, project, folder or last report, Command-N starts a session, Command-R renames, Command-Delete hides, Command-comma opens Settings and Escape backs out. The keys for the current pane are listed along the bottom.
- **Rename a session.** Click the name or press Command-R. A name you choose is kept until you pick Use Automatic Name. Needs `vapord` 0.5 or newer; with an older daemon Vapor says so instead of failing quietly.
- **Settings in the window.** Accounts and usage, the browser, extensions, the activity log and general preferences are tabs. Extensions lists what the daemon has loaded, what each one handles and its last error, with Customize on built-ins (to eject an editable copy into `~/.config/vapor/plugins`), Open Folder and Reload.
- **Reliable Rex hand-off.** Opening a session brings its Rex session, tab and pane to the front (yielding cooperative focus on macOS 14+ when Rex Remote Control is on, and looking up the session by ID then label otherwise), and tells you clearly if its pane or Rex session has already been closed.
- **VaporBrowser from anywhere.** A browser button sits in the window's sidebar and in the panel footer, and Command-Shift-B works in both.
- The panel's session rows gain **Show Details**, which opens the window on that session.
- **A count on the Dock icon** of the sessions waiting on you, while the window is open.
- **Quicker ways in.** A row under the pointer shows a button that opens it in Rex, a double-click does the same, and a finished session offers **Dispatch Again**, which puts its prompt and project back in New session.
- **Usage in full.** Accounts in the window's Settings show 5-hour and weekly meters with the time each resets.
- **With no sessions** the window opens on New session, and with no accounts it says to add one first.
- Typing a filter selects the first match, so Return opens what the search found.
- Selecting text in a prompt to copy it no longer takes the arrow keys away from the list.
- The panel closes when you click in the window, as it does for a click anywhere else.
- Closing the window hands the screen back to the app you were in.
- A minimised, hidden or covered window no longer keeps usage checks running.
- A list that loads or grows after it appears (extensions, accounts) no longer slides its first lines out of reach.

## 0.9.3

- **Reset sign-in for accounts pinned to this Mac** — Accounts added with `vapor accounts add --host` keep their reset **Sign in** button on the Mac they belong to. Vapor now asks the local daemon which Mac it is, instead of only learning host IDs from Cloud Relay.
- **Dismiss the right task** — Task IDs can repeat across Macs. Dismissing a session now targets the Mac of the row you clicked, on both Mac and iOS.
- **Refresh all Macs on iOS** — With **All Macs** selected, refresh probes every online Mac instead of whichever one the relay picked first.
- **Cloud Relay stays on vapor.town** — Release builds send the account token only to the built-in `vapor.town` relay; a relay address left in preferences is ignored outside debug builds.
- **An expired vapor.town sign-in no longer stops your sessions** — A rejected token is checked again a few seconds later before Vapor acts on it. When it really has expired, Vapor signs this app out and says so, but leaves the local daemon linked and its running sessions alone. Only **Sign out** in Settings unlinks this Mac.
- **Focus stays where you clicked** — Closing the panel by clicking into another app no longer pulls focus back to the app you were in before.
- **Attachments only go to this Mac** — Attachments are files on this Mac, so Vapor refuses to send them to another Mac through Cloud Relay and keeps your draft.
- **Steadier connection** — The live connection sends a heartbeat, reconnects after sleep, and backs off with jitter instead of retrying a failing server every second. Device sign-in uses your Mac's name.
- **Lighter Home** — Countdowns and relative times update on their own, so the whole Home list is no longer redrawn every second. The menu bar icon is read once.
- Install commands for `vapor` and Vapor Browser use immutable release tags instead of the `main` branch. Daemon commands time out after 30 seconds. The diagnostics log keeps its previous file when it rolls over. iOS no longer logs the device code or account email.
- The release workflow is pinned to a reviewed commit of the shared Hraness release workflow, and Browser admission authenticates its GitHub API reads so a busy runner can't fail a release.

## 0.9.2

- **The panel stays open.** Clicking the menu bar icon opened the panel and then closed it again. On current macOS the icon is drawn by a system process, so the release of that same click was read as a click somewhere else. The panel now closes only for a click that both starts and ends outside it, or a click on the icon. Dragging a file onto the panel still works. Copy Diagnostics now records why the panel opened or closed.

## 0.9.1

- Bundle Vapor Browser `v0.4.3` in place of `v0.4.2`. The bundled browser now refuses requests that come from a web page (a cross-origin or DNS-rebinding call to its local port), and can require a token for callers on other machines. Admitted through the same source, checksum, Developer ID and notarization checks. A browser that is already running keeps running the old version: run `vapor-browser service install` once, or log out and back in, to restart it on the new one.
- Menus are wide enough for their longest item again. In 0.9.0 the widest title was cut in the middle, so an account's menu read "Connect R…et Browser".

## 0.9.0

- **Needs you** — The menu bar item shows an amber count only for sessions the daemon reports as waiting on a named request (permission, question, sign-in, limit or error), and nothing otherwise. Those sessions are listed first on Home, tinted, with the request in the row. Requires `vapord` 0.4.0; with an older daemon there is no count rather than a guessed one. Sessions started by hand with `vapor claude` are listed too.
- **Compact Home** — Every session is two lines: a state mark and title, then where it runs, the model and what it last reported. Sessions come first (Needs you, Working, Ready), then accounts as single lines with inline 5h and 7d meters, then finished work folded to six rows.
- **Prompt field** — Grows with its text up to ten lines, then scrolls. Return and Shift-Return make a new line; Command-Return dispatches. Paste or drop files, folders and images, or use the paperclip; long pasted text becomes an attachment. Attachments are sent to the agent as file paths.
- **Project picker** — Opens inside the panel with a search field. Repositories show where they live, projects open in Rex are listed first, and git worktrees are folded into their repository unless open, recent, selected or searched for. Long names are cut in the middle, never at the edge.
- **Chrome** — The header `+` is gone (adding an account is below the account list), Settings is a cog in the footer, and every icon comes from one verified set in the bundled font.

## 0.8.1

- Share wire models, authenticated networking, secure token storage and visual components with a new iOS 17+ companion.
- Connect the local Mac to Cloud Relay through device approval and secure CLI linking. Browse hosts, target dispatch and account actions, and recover revoked or expired access.
- Add APNs signing configuration, push registration and host-aware notification navigation. The iOS app includes the canonical icon and fonts; signed distribution and physical-device delivery require separate release qualification.
- Pin the Apple client to a contract fixture produced by the actual Worker integration test, and cover auth races and native subprocess cancellation.
- Integrate the current obsidian native design with cloud subscription recovery. Open the local browser from the menu, preserve local-only reset recovery and wait for cancelled cloud linking before sign-out cleanup.
- Stage the explicitly admitted Browser helper (`v0.4.2`) for signed releases, preserving exact source, checksums, Developer ID and notarization evidence. It keeps handoff pages open after **Return to agent** and no longer crashes when Vapor lists browser profiles before any tab is open.
- Preserve vector provider artwork, model tier badges and usage freshness, with authenticated refresh scoped to the selected Mac and fenced across reconnects, and size smooth scroll documents at constrained viewport width so busy Home work summaries never clip. Keep the matte scroller overlaid on Macs without a trackpad so Home keeps its full width.

## 0.8.0

- **License: FSL-1.1-MIT** — Vapor for macOS is now licensed under the Functional Source License with an MIT future license. Each release becomes MIT two years after it ships.

## 0.7.2

- Add vector provider icons, distinct provider colors, automatic usage sync and model tier badges.

## 0.7.1

- Preserve non-activating hotkey toggling, inline account setup and clearer overflow menus.

## 0.7.0

- Align the native app with the vapor.town obsidian design, OpenMono glyphs, precision usage meters and keycaps.

## 0.6.1

- **Keep Quotas Visible During Active Work** — Home shows account usage before detailed tasks, even with eight active tasks and a three-line prompt. A compact blocked/working summary offers **View work** to jump to task details; clicking **Home** returns to quota usage. Includes a busy-state Retina checkpoint and updated journeys.
- **Repair Interactive Dogfood Checks** — Read qualified references from the native tool's snapshot JSON, find Dispatch after entering a prompt, and assert visible task navigation with fresh references.

## 0.6.0

- **Unified `Home` View — Accounts & Usage Front and Center** — Collapsed `Tasks` and `Pool` into a single `Home` tab (`Home | Activity`). Blocked and working tasks render first only when present; completed history follows accounts and browser status so finished tasks never bury quota bars. Removed the empty alphabetical project folder dump and added `Probe` links when usage is unavailable.
- **Strict `14pt` Geometric Symmetry & Truncated Project Pill** — Pinned `RootPopoverView` to `420×540pt` with `.clipped()`, enforced equal `14pt` horizontal margins across every screen and section, and capped the `[Project ▾]` menu pill at `148pt` with tail truncation so long repository names never widen the control row or shift the right-side toolbar icons.

## 0.5.0

- **Rex-Native Matte Charcoal Design (`420×540pt`)** — Rebuilt the floating panel to sit seamlessly beside Rex: `#1e1f22` panel surface (`14pt` continuous corners, `1pt` `#ffffff@12%` rim), `#2a2b30` recessed command input & controls, flat `#28292e` borderless hover rows, `#26272b` recessed inset callouts for active/blocked tasks, and a `38pt` Rex-style bottom tab bar with `[⌘↩]` / `[⌘⇧V]` keycap hints.
- **Bundled `OpenMono Nerd` Typography Everywhere** — Bundled `OpenMonoNerd-Regular.ttf` and `OpenMonoNerd-Bold.ttf` in both `Vapor.app` (`ATSApplicationFontsPath = Fonts`) and the SwiftPM resource bundle, registered at process startup via CoreText (`VaporFonts.register()`), with breathable `11.5pt–13.5pt` sizing and title-case section headers across every screen.
- **Grouped Rex Task Feed (`Blocked •`, `Working`, `Done`)** — Organized tasks into calm Rex-style sections with `28×28pt` provider badges (`C`, `X`, `A`), `session / window` subtitles, recessed status callouts, hover-revealed sibling dismiss buttons, and a flat `Projects` empty state.

## 0.4.0

- **Custom Obsidian Swiss-Grid macOS UI (`VaporTheme`)** — Rebuilt the entire macOS shell with Vapor Town dark-first obsidian tokens (`#121212` canvas, `#181818`/`#191919` cards, `#0d0d0d` wells, `#f2f2f0` ink, `#e85d2a` terracotta accent, `0.5pt` structural rules) and custom micro-components (`VaporToolButtonStyle`, `VaporStatusPill`, `VaporMonoChip`, `VaporUnderlineTabs`, `VaporMiniSegmented`) with zero stock macOS blue controls.
- **Borderless `FloatingPanel` (`NSPanel`)** — Replaced stock `NSPopover` with a crisp `400×520pt` borderless floating panel anchored 6pt below the menu bar status item, screen-clamped, with click-outside dismissal, IME-safe `Esc` handling, and zero dead top chrome.
- **Unified Command Composer, Actionable Empty State & Pinned Micro Footer** — Recessed `#0d0d0d` command composer with terracotta focus ring, inline `[Auto ▾]` and provider-tinted `[Claude ▾]` pills, high-contrast `Dispatch ⌘↵` button, clickable recent project chips in the empty `Tasks` state, thin 4pt quota bars in `Pool`, editorial `Activity` timeline, and a pinned `26pt` status footer.
- **Headless 2× Retina Visual Verification (`--render-snapshots <dir>`)** — Renders all 6 primary screens at `800×1040px` via SwiftUI `ImageRenderer` without opening a window or stealing focus.

## 0.3.1

- **Live Observability & Flight Recorder** — Added Linux-compatible `FlightRecorder`, `FlightLevel`, `FlightEvent`, and `DiagnosticsSnapshot` in `VaporMacCore`. `VaporApp` now records structured telemetry to `~/Library/Logs/vapor-mac.jsonl` (2 MB auto-truncation cap, `VAPOR_MAC_LOG_PATH` override), dumps an atomic `vapor-mac-state.json` snapshot on `SIGUSR1`, and includes a **Copy Diagnostics** button in Settings.
- **Deterministic Scenario Driver & `agent-desktop` Dogfood Harness** — Added `VAPOR_DAEMON_URL` / `VAPOR_BROWSER_URL` in-memory overrides, `VAPOR_MAC_WINDOW_MODE=1` (`370×520` titled dogfood window), crisp `.accessibilityIdentifier(...)` tags across all primary interactive views, zero-dependency `scripts/scenario-server.py` (HTTP + RFC 6455 WebSocket + mock `vapor-browser`), and `scripts/dogfood-ui.sh` with `AGENTS.md` runbook.

## 0.3.0

- **Vapor Browser Companion Card & 1-Click Install** — Sleek companion card in the `Pool` tab connecting to local `vapor-browser` (`http://127.0.0.1:7846`) on popover open: shows version, tab & profile counts, up to 5 open tabs with host/title, profile pills, sibling `×` close buttons, and `Close All`, plus **Start Daemon** when stopped or **Install Vapor Browser** (via zero-TCC self-deleting `.command` script) + copy-command button when not installed.
- **Editorial Activity Log (`Tasks | Pool | Activity`)** — Dedicated `Activity` tab with compact `All / Tasks / Pool` filter pills, subtle `Clear` action, colored event dots, monospace detail tags, and relative timestamps. `PoolReducer` caps history at 100 entries and deduplicates repeated `.taskUpdated` events with identical states.
- **`VaporMacCore` v0.3 Additions** — Added pure Foundation browser wire models (`BrowserHealthResponse`, `BrowserTab`, `BrowserProfileSummary`, `BrowserProfilesPayload`, `BrowserRPCEnvelope`, `BrowserStatus`), `LocalBrowserDiscovery`, `ActivityCategory`, `PoolReducer.clearActivity`, and `PoolReducer.filteredActivity`.

## 0.2.1

- **Fix signed `.app` bundle launch crash** — Load `MenuBarIcon` safely from `Bundle.main` and `Contents/Resources/VaporMac_VaporApp.bundle` without calling SwiftPM's fatal-erroring `Bundle.module` accessor.

## 0.2.0

- **Self-Organizing Rex Task Dispatch** — Pinned Quick Dispatch bar at the top of the popover (`⌘↵` to send) with `[Auto / Project ▾]` (discovered from `vapord`'s `/v1/projects`) and `[Claude / Codex ▾]` inline pills.
- **`⌘⇧V` Global Hotkey** — Carbon `RegisterEventHotKey` shortcut (zero Accessibility permissions required) toggles/opens the popover from any app and focuses the dispatch prompt; `Esc` closes the popover cleanly.
- **`Tasks | Pool` Live Feed & 1-Click Jump to Rex** — Segmented `Tasks | Pool` view streaming `task_updated` and `task_removed` events over `/v1/events`, with deterministic active-first task sorting (capped at 100), elapsed time, account badges, context-menu/hover dismiss, and 1-click focus that activates the target Rex session/window/block.
- **`VaporMacCore` v0.2 Wire Contract** — Added `TaskState`, `TaskRecord`, `DispatchRequest`, `DispatchResponse`, `FocusTaskResponse`, `DismissTaskResponse`, `ProjectInfo`, `RexFocusHelper`, updated Rust golden `v1.json` fixture assertions (12 `PoolEvent` variants), and extended 500-seed DST fuzzing with task bursts.

## 0.1.0

- Initial release of Vapor for macOS (`town.vapor.mac`, macOS 14+).
- Cross-platform `VaporMacCore` library with `vapord` wire contract models, deterministic `PoolReducer`, notification cooldown/dedupe policy, capped exponential backoff, slug/profile login planner, local daemon discovery, and 500-seed DST suite.
- Thin 7-file macOS menu bar shell (`VaporApp`) with `NSStatusItem` + `NSPopover`, WebSocket live pool updates, 1-click Probe / Claim Reset / Import / Hold / Remove, inline Add Account (Terminal `.command` launcher) and Settings (daemon URL, Launch at Login, Notifications, Sparkle 2 updates).
- Inside-out code signing bundler (`scripts/bundle-app.sh`), POSIX installer (`scripts/install.sh`), Linux-first CI, and signed/notarized DMG + Sparkle appcast release workflow.
