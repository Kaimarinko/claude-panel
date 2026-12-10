# Claude Panel

A floating macOS panel of one-click buttons for Claude Code. Each button holds a saved prompt: it can open a new session ready to send, send it for you, or run it in the background while you keep working and notify you when it's done. I use it after every meeting to turn the transcript into next steps, drafted emails and escalation paths without leaving what I'm doing.

![Claude Panel](docs/images/panel.png)

Native Swift (SwiftUI + AppKit), Swift Testing, no Xcode needed. The panel hides itself from screen shares and recordings; launch it with `--demo` for six made-up buttons in a window that screenshots can see. Design notes are in `docs/`.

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
- **Run a button:** click it. What happens depends on the button's "When pressed" setting:
  - **Fill in** (the default): a new Claude Code session opens with the prompt filled in,
    and you press Enter in Claude.
  - **Fill in and send:** as above, but the panel presses Enter for you. See "Auto-send".
  - **Run in background:** the prompt runs out of sight and a notification tells you when it
    is done. See "Background runs".
- **Edit a button:** right-click it for Edit…, Duplicate and Delete….
- **Reorder:** drag a button. A bar shows where it will land, between two buttons, and
  dropping on the plus moves it to the end.
- **Move the panel:** drag any empty space.
- **Panel menu:** right-click empty space for Reset position, Launch at login and Quit.
- **Close the editor:** Esc or Cancel.

## Auto-send

A button can press Enter for you once Claude opens, so the prompt is sent without a second step.
Set "When pressed" to "Fill in and send" in the button editor. A small paper plane appears on the circle.

- **Default folder only (~/Desktop/Claude).** Other folders make Claude show a trust prompt,
  and an automatic Enter could accept it. "Fill in and send" can't stay selected for them.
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

## Background runs

Set "When pressed" to "Run in background" and the button runs its prompt out of sight, so you
stay in the app you're using. A moon badge marks these buttons.

- **While it runs:** the ring becomes a spinning arc and the label reads "Running…". Pressing
  the button again only flashes it. Right-click adds **Stop run**. Different buttons can run
  at the same time, one run per button.
- **When it finishes:** a notification shows the first two non-empty lines of the answer, plus
  "N tools blocked (read-only)" if anything was refused. Click it to open the full session in
  Claude. The button keeps a small dot until you open the result, from the notification or from
  right-click **Open last result**.
- **If it fails:** the label turns red ("Run failed") for 3 seconds, and the tooltip and the
  notification give the reason. A run is stopped after 10 minutes ("Timed out").
- **Any folder works,** because the command-line Claude doesn't show the trust prompt.
- **Which Claude:** the command-line Claude bundled with the Claude app (the newest build that
  is marked verified), running Opus 5.5. `~/.local/bin/claude` is only a fallback and is too old
  for Opus 5.5 on this Mac.
- **Notifications:** macOS asks for permission on the first background press.
- **Slash-command skills work** in background runs (the editor's slash note only shows for the
  two fill-in modes).

### What read-only means

A background run can look but not change anything. The CLI is started with
`--tools Read,Glob,Grep,ToolSearch,Skill,TodoWrite`, so it has no shell, no web fetch and no
file writes at all, and a skill's `allowed-tools` can't add them back. On top of that, the panel
answers each tool request itself:

- **Read, Glob and Grep** only work inside the button's folder and these ~/.claude paths:
  `skills/`, `plugins/`, `CLAUDE.md`, `voice-profile.md`, `projects/*/memory/` and
  `scheduled-tasks/` (so a run can report a scheduled task's state, such as whether the
  granola-watcher already processed a meeting). A `..` in a path is refused anywhere, and so are
  unknown or alias input keys.
- **Nothing is written.** A step that changes a file, such as marking a meeting processed, belongs
  in the follow-up: open the result in Claude, pick the action, and it runs there with the app's
  usual permissions.
- **Connector tools** only run when the action name starts with get, list, search, read, query
  or fetch and contains no write word (send, update, create, execute, and so on).
- **Everything else is refused,** with one of two messages: "outside this button's folder" for
  file reads, or "can change or send data" for connector tools and the rest.

### Your own settings

- **Metabase:** `execute` and `retrieve` are approved exceptions, through the user settings.
  Search and list pass the rule anyway.
- **Other user allow rules** in `~/.claude/settings.json` that the rule would deny are passed
  as `--disallowedTools`, so they can't bypass it. Skill `allowed-tools` connector entries the
  rule would deny get the same treatment.
- **Runs refuse to start** (and say why) if a user allow rule grants a whole connector or uses
  a wildcard, if managed settings have any allow rule, or if settings add
  `additionalDirectories`.
- **Startup tripwire:** the CLI's init message must report the default permission mode and no
  built-in tool outside the list above. Otherwise the run fails ("Safety check failed"),
  including when no verified init message arrives before a tool request or an answer.

### Stopping

Stop run, quitting the panel, a reinstall (`./build.sh`) and SIGTERM all end the whole process
group of every run: SIGTERM first, then SIGKILL 3 seconds later for anything still there.
Quitting also waits for groups that are still draining.

### Log

`~/Library/Logs/ClaudePanel.log` gets one line per run: time, button name, session id, outcome,
duration and the refused tool names. The answer text is never logged.

### Known risk

Point background buttons at your own data. A run that reads untrusted content (a web page, an
email from outside) could be steered into a read-only call that carries data out, such as a
search query. The rule stops writes, not that.

## Where things live

- Buttons: `~/Library/Application Support/Claude Panel/buttons.json`
- Previous version: `buttons.previous.json` in the same folder (one change back)
- Position: `defaults read com.kaimarinko.claudepanel`
- Background run log: `~/Library/Logs/ClaudePanel.log`
- Each button stores its choice as `mode`. The v1.1 `autoSend` key is still written as a mirror
  (true only for "Fill in and send"), so rolling back to v1.1 keeps auto-send. Old files with
  only `autoSend` still load.

## Limits of the Claude app's link

- **The prompt is filled in, not sent.** You press Enter.
- **Slash commands don't run in the two fill-in modes** (background runs do run them). A leading `/` is turned into `／`, so write "Run the X skill"
  instead. Skills that only start from a typed slash command can't be launched from a
  button.
- **Prompts are cut at 14,336 UTF-16 characters.**
- **A link that names a folder makes the Claude app ask you to trust it every time,**
  whatever you chose before. So buttons using the default folder (~/Desktop/Claude) leave
  the folder out and open with no prompt, in the app's current folder (which was
  Desktop/Claude when tested). Buttons set to any other folder still get the prompt.

## Verified behaviour (24/11/2026 build)

- **Background runs (25/11/2026):** checked on screen, all passing:
  - a Granola count notified, and the click opened the session in Claude
  - a prompt to write a file created no file
  - a read of /etc/hosts was blocked and logged
  - Stop run left no processes behind
  - two runs at once
  - quitting mid-run left no processes behind
  - existing auto-send still works
  - Open last result
  - a slash-command skill runs in the background
  - "Fill in and send" can't stay selected for a non-default folder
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
