# Changelog

All notable changes to Vapor for macOS will be documented in this file.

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
