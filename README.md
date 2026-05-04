# SuperTouchBar

A native macOS app that turns the MacBook Pro Touch Bar into a live Mission
Control strip — see all your desktops and fullscreen spaces at a glance, and
tap any one to instantly switch.

```
┌────────────────────────────────────────────────────────────────┐
│  [📷snap1]  [iTerm2]  [Notion∣Memos]  [Whale]  [📷snap2]  [3] │
│                                                  ↑                │
│                                            active space (accent)  │
└────────────────────────────────────────────────────────────────┘
                       Touch Bar
```

## Features

- **Live Mission Control strip** in the Touch Bar:
  - Numbered desktops shown as captured thumbnails (auto-refresh while you're on them)
  - Single fullscreen apps shown as `[icon] AppName`
  - Split-view tiles shown as `[iconA] ∣ [iconB]` composite
- **Tap to switch** — instant transition to the tapped space
- **Active space indicator** — accent-colored highlight follows your current space, in sync with macOS state via CGS private API
- **Real-time updates** — adds/removes/merges/reorders detected within ~1.5s via NSWorkspace events plus a 5-second safety net
- **Background app** — `LSUIElement`, no Dock icon, registered as a hidden Login Item

## Requirements

- A MacBook Pro with a hardware Touch Bar (2016–2022 13" base models, including the M1/M2 13" MBPs — Touch Bar was discontinued from 2023 models onward)
- macOS 13 (Ventura) or later
- [BetterTouchTool](https://folivora.ai/) running with its webserver enabled (port 49563)

### Why BetterTouchTool is required

macOS exposes no public API to programmatically switch Spaces. Multiple
private-API paths were tried during development — direct CGS calls, AX raise,
synthesized CGEvent posts, the `CGSSpaceSetCompatID` swap trick — and on
macOS 14 (Sonoma) and later, every approach short of partial SIP disable
either fails outright or behaves erratically.

What does work reliably is BTT's `trigger_action/` HTTP endpoint, which
delegates to its own deeper hooks. SuperTouchBar uses BTT for the
"switch to desktop N" action only — no triggers need to be registered in
BTT's GUI; the call is fully inline.

For fullscreen-app spaces, SuperTouchBar uses public `NSRunningApplication.activate`
directly (no BTT needed for those).

## Installation

```bash
git clone https://github.com/<your-username>/superTouchBar.git
cd superTouchBar
./build-app.sh    # build release .app bundle into dist/
./install.sh      # install to /Applications + post-setup
```

`install.sh` performs:

1. Stops any running instance
2. Copies `dist/SuperTouchBar.app` to `/Applications/`
3. Disables Mission Control's "Automatically rearrange Spaces by recent use"
   (`defaults write com.apple.dock mru-spaces -bool false`) so your strip
   order stays stable
4. Registers the app as a hidden Login Item (auto-starts on login)
5. Launches it

### One-time permission setup

On first launch, macOS will prompt for three permissions in
**System Settings → Privacy & Security**. Toggle each one ON for SuperTouchBar:

| Permission | Used for |
|---|---|
| Accessibility | Querying window state, raising windows across spaces |
| Automation (System Events) | AppleScript fallback for keyboard-driven space navigation |
| Screen Recording | Capturing desktop thumbnails for the Touch Bar |

After granting all three, relaunch SuperTouchBar.

### BetterTouchTool setup

1. Install [BetterTouchTool](https://folivora.ai/)
2. **BTT preferences → Advanced → Webserver**: enable "Webserver on Port 49563"
3. **BTT preferences → Advanced → General**: leave Touch Bar mode at the default ("Apple Touch Bar") so BTT doesn't claim the Touch Bar itself — SuperTouchBar uses the Touch Bar; BTT just exposes the HTTP API.

You do **not** need to create any triggers in BTT. SuperTouchBar calls BTT's
predefined "Switch to Desktop N" action via inline HTTP.

## Architecture

```
SuperTouchBar.app  (LSUIElement / accessory)
│
├── SpaceProvider       CGS-based live read of Mission Control state
├── SpaceObserver       7 NSWorkspace events + 5s safety net
├── SnapshotManager     Periodic CGDisplayCreateImage capture of active desktop
├── SpaceController     Tap → jump dispatch:
│                         ├ desktop      → BTT trigger_action (Switch to Desktop N)
│                         └ fullscreen   → NSRunningApplication.activate
├── TouchBarController  System-modal Touch Bar via _addSystemTrayItem +
│                       presentSystemModalTouchBar private API
├── SpaceCellView       NSButton subclass, custom layer-rendered active state
└── IconResolver        NSWorkspace icons + composite drawing for tile spaces
```

Key CGS private symbols used (declared in `Core/PrivateSymbols.swift`):
`CGSMainConnectionID`, `CGSCopyManagedDisplaySpaces`, `CGSSpaceCopyOwners`,
`CGSGetActiveSpace`, `CGSCopyManagedDisplayForSpace`, `CGSCopySpacesForWindows`,
`_AXUIElementGetWindow`, plus the AppKit private Touch Bar selectors
`addSystemTrayItem:` and `presentSystemModalTouchBar:systemTrayItemIdentifier:`.

## Limitations

- **Touch Bar hardware only** — Apple discontinued the Touch Bar in 2023, so
  this project's lifetime is bounded by your hardware lifecycle.
- **Drag-reorder of desktops via Touch Bar is not implemented.** The
  `CGSSpaceSetCompatID` swap that yabai uses no longer works on macOS Sonoma+
  without partial SIP disable. Drop into Mission Control overview and
  reorder there.
- **Single-display only.** External-monitor Spaces are visible in MC but
  SuperTouchBar's strip only reflects the main display.
- **Multi-step swipe fallback** when BTT is unavailable. Falls back to
  `Ctrl+arrow` AppleScript injection — works but ~550ms per step. With BTT
  running, jumps are single-keystroke instant.
- **Re-grant after rebuild.** When developing locally, each `swift build`
  produces a slightly different binary signature, which can reset macOS
  permission grants. The release bundle (`build-app.sh`) is ad-hoc signed
  with a stable identity, so installed-from-`/Applications` use is stable.

## Development

```bash
./run-dev.sh           # build debug + run with stderr logging visible
./run-dev.sh --rebuild # force clean rebuild
```

Logs stream live with timestamps and module tags (`[Spaces]`, `[Jump]`,
`[TouchBar]`, `[Snapshot]`). Mission Control changes appear under `[Spaces]`,
tap → jump under `[TouchBar]` + `[Jump]`, snapshot captures under
`[Snapshot]`.

## Acknowledgments

- [yabai](https://github.com/koekeishiya/yabai) — primary reference for CGS
  private symbols and space management techniques
- [AltTab](https://github.com/lwouis/alt-tab-macos) — reference for
  `_AXUIElementGetWindow` and cross-space window focus patterns
- [MTMR](https://github.com/Toxblh/MTMR) — reference for system-modal Touch
  Bar presentation (tray item anchor + `presentSystemModalTouchBar`)
- [BetterTouchTool](https://folivora.ai/) — the closed-source tool that
  bridges the SkyLight gap macOS Sonoma left for third-party Space switching

## License

MIT — see [LICENSE](LICENSE).
