# Claude Panel

A floating macOS panel of buttons. Each button opens a new Claude Code session in the
Claude desktop app with a saved prompt filled in, ready to send.

Design: `docs/superpowers/specs/2026-11-24-claude-panel-design.md`
Plan: `docs/superpowers/plans/2026-11-24-claude-panel.md`

## Build and install

    ./build.sh

This script:
- runs the tests, retrying the known Command Line Tools `TestingMacros` plugin flake
- builds a release binary
- signs it with the "Claude Panel Local" certificate (a self-signed code-signing identity in the login keychain), then prints the designated requirement
- installs it to `~/Applications/Claude Panel.app`
- relaunches it

Without that certificate, build.sh falls back to ad-hoc signing and prints a warning. Ad-hoc
signatures change on every build, so Accessibility permission (used by auto-send) is lost
each time you rebuild.

You don't need Xcode; Command Line Tools are enough. Two things that implies:
- **Tests use Swift Testing.** XCTest isn't available without Xcode.
- **Views can't use SwiftUI's `@State`.** Its macro plugin ships only with Xcode, so views
  use `@StateObject` holders instead. Don't add `@State`, `@Entry` or other SwiftUI macros.

## Using it

- **Add a button:** click the plus and fill in the name, prompt, icon, ring colour and folder.
- **Run a button:** click it. A new Claude Code session opens with the prompt filled in,
  and you press Enter in Claude.
- **Edit a button:** right-click it for Edit…, Duplicate and Delete….
- **Reorder:** drag a button. A bar shows where it will land, between two buttons, and
  dropping on the plus moves it to the end.
- **Move the panel:** drag any empty space.
- **Panel menu:** right-click empty space for Reset position, Launch at login and Quit.
- **Close the editor:** Esc or Cancel.

## Auto-send

A button can press Enter for you once Claude opens, so the prompt is sent without a second step.
Tick "Send automatically" in the button editor. A small paper plane appears on the circle.

- **Default folder only (~/Desktop/Claude).** Other folders make Claude show a trust prompt,
  and an automatic Enter could accept it. The checkbox is disabled for them.
- **One-time permission.** Posting a keypress needs Accessibility: System Settings → Privacy &
  Security → Accessibility → Claude Panel. The first press shows the system prompt and only
  fills in the prompt; press Enter yourself that time, grant access, then press again.
- **Timing.** It waits for Claude to be in front, then 1.5 seconds (3 seconds if Claude had to
  launch) before pressing Enter. If Claude isn't in front by then, or you're holding Cmd, Opt,
  Ctrl or Shift, it doesn't send, and the label turns red ("Not sent").
- **A fixed delay can't guarantee the new session has focus.** On a slow start the Enter can
  arrive early; if so, press it yourself.
- **If it says "Allow access" although Claude Panel is switched on** in the Accessibility list,
  remove it from the list with the minus button and press again. That can happen after an old
  ad-hoc-signed build. The system prompt shows at most once per launch.
- **It doesn't confirm the send worked.** It posts the key and stops.
- **Use it for read-only prompts,** not ones that draft or send messages.

## Where things live

- Buttons: `~/Library/Application Support/Claude Panel/buttons.json`
- Previous version: `buttons.previous.json` in the same folder (one change back)
- Position: `defaults read com.kaimarinko.claudepanel`

## Limits of the Claude app's link

- **The prompt is filled in, not sent.** You press Enter.
- **Slash commands don't run.** A leading `/` is turned into `／`, so write "Run the X skill"
  instead. Skills that only start from a typed slash command can't be launched from a
  button.
- **Prompts are cut at 14,336 UTF-16 characters.**
- **A link that names a folder makes the Claude app ask you to trust it every time,**
  whatever you chose before. So buttons using the default folder (~/Desktop/Claude) leave
  the folder out and open with no prompt, in the app's current folder (which was
  Desktop/Claude when tested). Buttons set to any other folder still get the prompt.

## Verified behaviour (24/11/2026 build)

- **Auto-send (25/11/2026):** checked on screen. It covers the Accessibility grant, sending on
  its own, a held Shift blocking the send, the checkbox disabling for other folders, and the badge.
  It also covers the races:
  - a second press for another folder while Claude is starting gets no Enter on its trust
    prompt, tried at about 0.5 and 2 seconds
  - a Delete… dialog opened during the wait is left unanswered

  The Accessibility grant survives rebuilds now that builds are signed with "Claude Panel Local".
  A cold-start send (Claude quit beforehand) on its own hasn't been tested.
- **Screen sharing:** the panel and the editor are hidden from a QuickTime screen
  recording. Zoom and Meet haven't been tested; they may differ on newer macOS. Alerts
  and right-click menus are always visible.
- **Launch at login:** uses SMAppService and is enabled. It's listed in System Settings →
  Login Items and survived more than ten rebuilds, so the LaunchAgent fallback wasn't
  needed. It also started by itself after a full restart (24/11/2026).
- **Prompt cap:** confirmed live. A link with 14,336 "a"s plus `END` arrived without `END`.
- **Display unplug:** not tested. In code, the panel moves to the top right of the
  menu-bar screen when its spot is no longer on any display, and that fallback spot isn't
  saved.
- **Checked on screen:**
  - add, validation, create, and run
  - colour and folder pickers keep the editor open
  - a new row grows downward without flicker
  - drop between buttons and on the plus
  - delete, duplicate and fade
  - cut, copy and paste in the editor, and the editor growing for errors
  - Esc in both editors, and Esc on dialogs over the editor
  - focus returns to your previous app after Save or Cancel

## Behaviour that differs from, or goes beyond, the spec

- **Failure feedback:** the label under the circle turns red for 3 seconds ("Folder
  missing", "Can't open" or "Bad link"). The tooltip explains the failure and the ring
  turns red.
- **Save checks:** besides an empty name or prompt and an unknown icon, Save is also blocked
  for a missing folder or an invalid colour. Field errors appear after the first Save
  attempt; the slash and length notes appear as you type.
- **Editor behaviour:**
  - It stays open when you click elsewhere, and closes on Save, Cancel or Esc.
  - It closes by itself if its button is deleted or the file becomes unreadable.
  - The panel stays at full strength while it's open.
- **Reorder:** works by inserting between buttons rather than swapping slots.
- **Edits made outside the panel:** nothing watches `buttons.json`.
  - An outside edit is picked up on your next change, which is refused once with "changed
    outside the panel, so it was reloaded. Try again". Relaunching also picks it up.
  - After fixing a damaged file, quit and reopen.
  - If you re-save a button that was also changed outside, your editor's version wins.
- **Previous copy:** it's one change deep. Every real change replaces it, including a
  reorder; a change that alters nothing doesn't.
- **File details:** unknown JSON keys are dropped on save, and a symlinked `buttons.json`
  is replaced by a regular file.
- **Growth near the bottom of the screen:** the panel always grows downward with its top
  edge fixed, so near the bottom it can extend off screen.
- **Additions:**
  - a forced dark appearance
  - a single-instance guard
  - a hidden Edit menu for cut, copy, paste, undo, redo and select all (there's no Cmd-Q;
    quit from the panel menu)
  - Launch at login is unavailable when run unbundled (`swift run`)
