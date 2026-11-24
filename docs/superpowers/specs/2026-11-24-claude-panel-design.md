# Claude Panel: design

Date: 24/11/2026
Status: implemented (build-v1, 24/11/2026). Outcomes are in README "Verified behaviour"; deviations are in README "Behaviour that differs from, or goes beyond, the spec".

## Purpose

A small floating panel on the Mac desktop holding user-defined buttons. Each button
opens a new Claude Code session in the Claude desktop app with a saved prompt already
filled in, ready to send. The aim is one click to a ready-to-send prompt.

## Verified premises (24/11/2026)

- The Claude desktop app handles `claude://code/new?q=<prompt>&folder=<path>`
  (`prompt` is an alias for `q`). This was read from the URL handler in
  `/Applications/Claude.app/Contents/Resources/app.asar` and tested live.
- The link **prefills** the prompt. The user must press Enter to send it, which
  was confirmed in the test.
- A prompt starting with `/` arrives with a full-width `／`, so slash commands
  can't be run through the link. Plain-language prompts ("Run the X skill") work.
- Sessions opened this way are normal app sessions with the app's connectors.
- The Swift toolchain is available through Command Line Tools
  (`/usr/bin/swiftc`, Swift 6.4); Xcode is not installed. The Mac is arm64 on
  macOS 26.7.3.

## Scope

In v1:

- A floating panel with a grid of buttons and a plus button for adding more
- Add, edit, duplicate, delete and reorder buttons
- A name, prompt, icon, ring colour and folder for each button
- Pressing a button opens a prefilled Code session; the user presses Enter
- Fade at rest, full strength on hover
- Position remembered, launch at login, hidden from screen sharing (best effort)

Out of v1 (deliberately):

- Auto-send. It would need Accessibility permission and simulated keypresses,
  which are fragile. (Added in v1.1, 24 to 25/11/2026: default folder only.)
- Prompt placeholders such as `{clipboard}` and `{date}`
- Actions other than Claude prompts, such as shell scripts
- A menu bar icon

## 1. Window and look

- The window is a borderless, non-activating `NSPanel` at floating level.
  Clicking it doesn't take focus from the frontmost app.
- Dragging any empty area moves the panel. Dragging a button reorders buttons.
- The default position is the top right of the main screen, about 16pt below
  the menu bar and 16pt from the right edge.
- The last position is saved and restored. If the saved frame is no longer on
  any connected screen, the panel moves back to the default position.
- The panel appears on every Space (`canJoinAllSpaces`) but not over full-screen
  apps.
- The panel has no Dock icon (`LSUIElement`).
- The background is real macOS translucent material (`NSVisualEffectView`) with a
  corner radius of about 22pt.
- Buttons are 56pt circles, 4 slots per row. The top edge stays fixed and the
  panel grows downward.
- The plus always takes the next free slot. With 0 buttons, the panel is one row
  with the plus in slot 1. Adding a 4th button moves the plus to row 2.
- At rest, the whole panel is at about 50% opacity, with no desaturation so
  that ring colours stay recognisable. On hover it fades to 100% over about
  0.2s. Both values are constants, easy to tune.
- The panel is hidden from screen capture with `sharingType = .none`. Newer
  macOS versions may not honour this for capture tools built on ScreenCaptureKit
  (Zoom, Meet). This must be tested; if it doesn't work, the limitation is
  documented rather than worked around.
- Right-clicking an empty area of the panel gives Reset position, Launch at
  login (a checkmark toggle, on by default) and Quit. After quitting, the app is
  reopened from Spotlight.

## 2. Buttons and editing

- Each button is a circle with a coloured ring and a white SF Symbol in the
  middle (default `play.fill`).
- The name sits underneath on one line, truncated with an ellipsis.
- Hovering shows a tooltip with the full name and the first line of the prompt.
- On press, the ring flashes briefly, then the app opens
  `claude://code/new?q=<prompt>&folder=<folder>` through `NSWorkspace`. If the
  Claude app isn't running, macOS launches it.
- **Add:** clicking the plus opens a popover anchored to it, with these fields:
  - Name (required)
  - Prompt (multi-line, required)
    - If it starts with `/`, an inline note explains the slash conversion and
      suggests "Run the X skill" wording.
    - If it's over the app's prompt length cap, an inline warning appears.
  - Icon: a grid of about 40 curated SF Symbols, plus a text field that
    accepts any SF Symbol name. An unknown name shows an inline error.
  - Ring colour: 8 preset swatches (grey, green, blue, purple, pink, orange,
    yellow, red) plus a Custom swatch that opens the system `ColorPicker`.
    Default is grey.
  - Folder: default `~/Desktop/Claude`, with a Choose… button that opens a
    folder picker.
  - Save with an empty required field shows an inline error next to that field
    and doesn't save.
- **Right-click on a button** gives Edit… (the same popover, prefilled),
  Duplicate (copies every field including colour and inserts the copy after the
  original) and Delete (asks for confirmation first).
- **Reorder:** drag a button onto another slot. The plus always stays last.

## 3. Storage, build and launch

| What | Where |
|---|---|
| Source and build script | `~/Desktop/Claude/Tools/claude-panel/` |
| Remote | private GitHub repo `Kaimarinko/claude-panel` (personal account, not the company org) |
| Installed app | `~/Applications/Claude Panel.app` |
| Buttons | `~/Library/Application Support/Claude Panel/buttons.json` |
| Previous version | `~/Library/Application Support/Claude Panel/buttons.previous.json` |
| Panel position, login toggle | `UserDefaults` |

- `buttons.json` holds a schema `version` and an ordered `buttons` array. Each
  entry has `id` (UUID), `name`, `prompt`, `icon`, `ringColor` (hex `#RRGGBB`)
  and `folder` (absolute path).
- Every change saves immediately with an atomic write. Before each write, the
  current file is copied to `buttons.previous.json`.
- If `buttons.json` doesn't exist, the app starts with zero buttons.
- If `buttons.json` exists but can't be parsed, the panel shows an error state
  instead of the grid ("Couldn't read buttons.json" plus the path). It never
  writes to the file in that state, so a broken file is never replaced by an
  empty one.
- `build.sh` compiles with `swiftc`, assembles the `.app` bundle (Info.plist
  with `LSUIElement`), signs it locally with an ad-hoc signature, and installs
  it to `~/Applications`.
- Launch at login uses `SMAppService.mainApp`. If that refuses an ad-hoc signed
  app, the fallback is a LaunchAgent plist in `~/Library/LaunchAgents`. Either
  way, it's visible in System Settings → General → Login Items.

## 4. Structure, errors and testing

Components:

| Component | Responsibility | Depends on |
|---|---|---|
| ButtonStore | Load and save JSON, keep the previous copy, detect a corrupt file | Foundation |
| LinkBuilder | Build the `claude://code/new` URL with correct encoding; report a leading slash or an over-cap prompt | Foundation |
| PanelController | NSPanel setup, position save and restore, off-screen check, hover fade, sharing type, background menu | AppKit |
| GridView | Circles, plus slot, context menus, drag to reorder | SwiftUI, ButtonStore |
| ButtonEditor | Add/edit popover, validation, icon picker, colour swatches | SwiftUI |
| LoginItem | Register and unregister launch at login (SMAppService or LaunchAgent) | ServiceManagement |

Errors are always shown, never silent:

- **Claude fails to open** (`NSWorkspace` reports failure): the ring flashes red
  and the tooltip says "Couldn't open Claude".
- **The button's folder no longer exists:** the ring flashes red and the
  tooltip names the missing folder. No session is opened.
- **Corrupt `buttons.json`:** the error state described in section 3.

Automated tests (ButtonStore, LinkBuilder):

- **LinkBuilder:** `&`, `?`, `#`, `+`, `%`, new lines, emoji and spaces in folder
  paths round-trip intact. A leading `/` is flagged. The over-cap warning
  triggers at the cap.
- **ButtonStore:** save then reload is lossless. A corrupt file is refused and
  left byte-for-byte unchanged. The previous copy is written before each save.
  A missing file means zero buttons.
- **Harness:** the first build step checks whether `swift test` (XCTest or Swift
  Testing) works with Command Line Tools alone. If it doesn't, the tests run
  from a small self-check executable target instead.

Manual checklist, run on the Mac:

- Fade at rest and on hover
- Drag to move, drag to reorder
- The panel moves back after the external display is unplugged
- The 4th button adds a row
- The panel is hidden in a Zoom or Meet screen share
- Launch at login
- A real press opens a prefilled session in the right folder

## Open items to resolve during the build

- Prompt length cap: **resolved during planning.** `pN = 14336`, the definition
  nearest the handler in `app.asar`, applied as `.slice(0, pN)` (UTF-16 units).
  **Confirmed live:** a link with 14,336 "a"s plus `END` arrived without `END`.
- Whether `SMAppService` accepts an ad-hoc signed app: **yes.** It's enabled, survived more than ten rebuilds, and the LaunchAgent fallback was never used. It also starts by itself after a restart.
- Whether `sharingType = .none` hides the panel from capture: **hidden from QuickTime screen recording** (the panel and the editor). Zoom and Meet are untested.
- `swift test` with Command Line Tools only: **resolved during planning.** Swift
  Testing works; XCTest does not (`unable to resolve module dependency: 'XCTest'`).
  Tests use Swift Testing, so no self-check executable is needed.
