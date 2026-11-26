# Claude Panel: background runs (design)

Date: 25/11/2026
Status: implemented (25/11/2026).

## Purpose

A button can run its prompt in a background Claude session, so you stay in the app you're
using. When the run finishes, a notification shows the start of the answer, and clicking it
opens the full session in the Claude app.

## Changes during the build

Where the code differs from the design below, the code wins.

- **`--tools` allowlist:** the CLI is started with `--tools Read,Glob,Grep,ToolSearch,Skill,TodoWrite`.
  A live probe showed a skill's `allowed-tools` could run Bash unprompted. This also removes
  the read-only shell commands the design had allowed.
- **The connector verb rule:** the action name is split on `_`, `-`, `.` and camelCase, words
  that repeat the server's name are skipped, any write or egress word denies, and every `__`
  split of the tool name must pass. A bare `^(get|list|...)` prefix was too loose.
- **Path rules tightened:** `~/.claude` is narrowed to skills, plugins, CLAUDE.md,
  voice-profile.md and projects/*/memory, plus scheduled-tasks/ (read only, added 26/11/2026 so
  the Transcript button can report granola-watcher's state; marking a meeting processed moved to
  the follow-up). `..` is refused anywhere. Glob's path and pattern
  are joined before checking. Unknown or alias input keys are refused, and required keys are
  enforced.
- **AllowRuleGuard and SkillToolGuard:** user allow rules and skill `allowed-tools` connector
  entries that the policy would deny are passed as `--disallowedTools`. Runs refuse to start
  for whole-connector or wildcard allow rules, managed-settings allow rules and
  `additionalDirectories`. Allow rules are applied by the CLI before the panel is asked, so
  the policy alone couldn't catch them.
- **The init tripwire:** the init message must show the default permission mode and no
  unexpected built-in tool. It fails closed when the init message is missing.
- **Process-group kill:** SIGTERM then SIGKILL to the whole group, including after a result.
  `terminateAllForQuit` also drains groups still pending, the app turns SIGTERM into a normal
  quit so runs are stopped, and build.sh quits the app gracefully before replacing it.
- **CLI selection:** a bundled build needs a `.verified` marker, and the environment adds
  `LANG`. Node must have `npx`.
- **BackgroundRunner moved into PanelCore,** so it is tested with fake-CLI scripts.
- **The `autoSend` v1.1 mirror** is kept on save, so rolling back keeps auto-send.
- **Two deny messages:** "outside this button's folder" for file reads, and "can change or
  send data" for connector tools and the rest.
- **Slash commands verified** to run in `-p` (see the premises).

## Verified premises (25/11/2026, on this Mac)

- **The link can't do this.** `claude://code/new` only fills in the prompt. The handler in
  `app.asar` reads `q`/`prompt`, `folder`, `file`, `environment` and `runner_pool`, and has no
  send option. It also brings Claude to the front.
- **The command-line Claude can.** The Claude app ships its own copy:
  `~/Library/Application Support/Claude/claude-code/<version>/<hash>/claude.app/Contents/MacOS/claude`
  (2.1.331 today). It is signed in through Kai's claude.ai account (team plan).
- **`~/.local/bin/claude` is too old.** It is 2.1.81, and the API refuses `claude-opus-5-5` for it:
  `claude_code_version_too_old`, 2.1.280 or newer required. The bundled copy runs Opus 5.5.
- **Connectors need a ready check.**
  - A plain `claude -p "<prompt>"` fixes its tool list at start. At that point the claude.ai
    connectors are still `pending`, and they are never added later. A 20s sleep inside the run
    didn't help, and Granola answered NO_GRANOLA.
  - Streaming mode works: `--input-format stream-json`, then polling the
    `{"type":"control_request","request":{"subtype":"mcp_status"}}` request until no server is
    `pending`. That took 4 to 6s, after which all 16 signed-in connectors were connected and a
    Granola count worked.
  - The other 21 connectors report `needs-auth`. Kai never connected them.
- **The panel can decide each tool.**
  - It launches with `--permission-mode default --permission-prompt-tool stdio`.
  - Each tool that needs approval arrives as a `control_request` with subtype `can_use_tool`.
  - The panel answers with `{"behavior":"allow","updatedInput":…}` or
    `{"behavior":"deny","message":…}`.
  - Tested: Granola `search_meetings` was allowed. `touch <file>` was refused and the file was
    not created.
- **Other routes failed.**
  - A PreToolUse hook's "allow" is ignored in `dontAsk` mode. In `default` mode the org policy
    answered "Your organization requires approval for this tool" instead. Hook "deny" does work.
  - `--allowedTools mcp__claude_ai_Granola` with `dontAsk` works, but it allows whole connectors,
    write tools included.
- **Settings sources matter.**
  - `~/Desktop/Claude/.claude/settings.local.json` holds 313 accumulated allow rules, including
    `Bash(pip3 install:*)`. `--setting-sources user` skips them.
  - User settings add 4 Metabase allow rules (`execute`, `search`, `list`, `retrieve`) and 3
    hooks (skills freshness, voice profile, memory index check).
  - User settings set `defaultMode: bypassPermissions`. The explicit `--permission-mode default`
    overrides it.
- **Claude Code pre-approves read-only shell commands.** `echo hello` ran without reaching the
  panel, with or without user settings. Writing commands do reach the panel.
- **Node for Metabase.** From a clean environment, `metabase-mcp` (run by npx) fails unless PATH
  includes the nvm Node bin (`~/.nvm/versions/node/v24.14.1/bin` today).
- **Opening a run in the app.** `claude://resume?session=<uuid>` imports a command-line session
  into the Claude app and opens it. Verified live by Kai.
- **Slash commands run in background runs.** `-p "/keybindings-help"` was handled by the CLI
  itself, with 0 model turns. So the editor's slash note is shown only for the two fill-in modes.
- **Notifications work for the cert-signed bundle** (verified on screen, 25/11/2026). A
  notification posts and clicking it opens the session in Claude.
- **Slash commands run in background runs** (verified on screen, 25/11/2026).

## Scope

In:

- A three-way **When pressed** setting per button: Fill in, Fill in and send, Run in background
- The background runner, the read-only rule, notifications, and opening a result in Claude
- Run state on the circle: spinning arc, unread dot, failure label, plus a background badge

Out:

- Write actions in background runs (sending, drafting, editing files)
- A per-button model, tool or connector choice. Every run uses Opus 5.5 and the same rule.
- Showing the answer on the panel itself
- Keeping results across a panel relaunch (notifications still open their session)
- Queuing or repeating runs

## 1. Using it

- **When pressed** replaces the "Send automatically" checkbox in the editor:
  - *Fill in* (the default, today's behaviour)
  - *Fill in and send* (today's auto-send, still limited to the default folder)
  - *Run in background*
- An existing button with `autoSend: true` reads as *Fill in and send*.
- *Run in background* works with any folder, because the command-line Claude doesn't show the
  trust prompt.
- **Badges:** *Fill in and send* keeps the paper plane. *Run in background* shows a moon.
- **While a run is going:**
  - The ring becomes a spinning arc and the label reads "Running…".
  - Pressing the button again only flashes it.
  - Right-click adds **Stop run**.
  - Other buttons can run at the same time, one run per button.
- **When it finishes:**
  - A notification appears. The title is the button name, and the body is the first two
    non-empty lines of the answer.
  - If any tools were refused, the body adds "N tools blocked (read-only)".
  - Clicking the notification opens `claude://resume?session=<id>`.
  - The button shows a small dot until the result is opened, from the notification or from
    right-click **Open last result**.
- **On failure:**
  - The label turns red with "Run failed" for 3 seconds, like the existing failure labels.
  - The tooltip and the notification give the reason.
  - If a session id exists, clicking the notification opens that session.

## 2. How a run works

1. **Find the CLI.**
   - Prefer the bundled copy with the highest version: semantic comparison, and the file must
     be executable.
   - Fall back to `~/.local/bin/claude`.
   - If neither exists, fail with "Claude command line not found".
2. **Check the folder** with the existing folder check.
3. **Launch.**
   - The process starts in the button's folder with these arguments:
     `-p --input-format stream-json --output-format stream-json --verbose --model claude-opus-5-5 --permission-mode default --permission-prompt-tool stdio --setting-sources user`
   - It gets a clean environment: HOME, USER, LOGNAME, and a PATH of `~/.local/bin`, the newest
     `~/.nvm/versions/node/*/bin`, `/opt/homebrew/bin`, then the system paths.
   - stdin, stdout and stderr are pipes.
4. **Wait for connectors.**
   - Send `mcp_status` once a second, then send the prompt when no server is `pending`, or at
     20s.
   - If it's sent at 20s with servers still pending, the notification adds "some connectors
     weren't ready".
5. **Send the prompt** as one `{"type":"user","message":{"role":"user","content":<prompt>}}` line.
6. **Run.**
   - Read stdout line by line.
   - Take the session id from the `system`/`init` message.
   - Answer every `can_use_tool` request with `BackgroundPolicy` (section 3), and record each
     refusal.
7. **Finish.**
   - On the `result` message, close stdin and let the process exit, terminating it after 5s.
   - Then notify, update the button, and write the log line.
8. **Limits.**
   - A run is stopped after 10 minutes ("Timed out").
   - **Stop run** sends SIGTERM, then SIGKILL after 3s.
   - Quitting the panel stops every run.
   - A process that exits without a `result` is "Run ended unexpectedly", with the last 300
     characters of stderr in the log.
9. **Ask for notification permission** on the first background press.

## 3. The read-only rule (`BackgroundPolicy`)

It is a pure function, `decide(toolName, input, folder, home) -> .allow | .deny(reason)`.

Allow:

- `ToolSearch`, `Skill` and `TodoWrite`.
- `Read`, `Glob` and `Grep`, when every path in the input is inside the button's folder or
  `~/.claude`.
  - The input fields checked are `file_path`, `path` and `notebook_path`. A missing path counts
    as the folder.
  - Paths are expanded, standardised and symlink-resolved before the prefix check, and the
    prefixes are resolved the same way.
- MCP tools (`mcp__<server>__<action>`) whose action matches `^(get|list|search|read|query|fetch)(_|$)`.

Deny with "Claude Panel background runs are read-only":

- everything else, including Write, Edit, NotebookEdit, Bash, WebFetch, WebSearch, Agent,
  connector write actions and unknown tools

Allowed by Claude Code before the panel is asked:

- no shell commands: `--tools` removes Bash and every other built-in tool outside the allowlist
- Kai's two approved Metabase exceptions, `execute` and `retrieve`, through his user settings
  (`search` and `list` pass the policy anyway)

Other user allow rules the policy would deny are passed as `--disallowedTools` (see the
changes above).

Known risk: a run that reads untrusted content could be steered into a read call that carries
data out, such as an external search query. Background buttons are meant for prompts over
Kai's own data.

## 4. Structure

PanelCore (pure, unit-tested):

| Unit | Does |
|---|---|
| `PressMode` | `.fill / .fillAndSend / .background` on `PanelButton`. Decodes the legacy `autoSend`, and keeps the default-folder limit for `.fillAndSend` |
| `BackgroundPolicy` | The rule in section 3 |
| `StreamProtocol` | Encodes the status request, prompt and permission answers. Parses lines into `init(sessionId)`, `toolRequest(id, name, input)`, `mcpStatus(id, pendingCount)`, `result(text, isError, denials)` and `other` |
| `CLILocator` | Picks the newest bundled CLI from a directory listing, with semantic version comparison |
| `RunSummary` | Notification title and body, including the blocked count and the not-ready note |

App:

| Unit | Does |
|---|---|
| `BackgroundRunner` | One process per run, with the stages launching → waitingForConnectors → running → finished or failed, timers and stop |
| `RunRegistry` | ObservableObject holding each button's state (idle, running, unread(sessionId), failed(reason)) |
| `Notifier` | UNUserNotificationCenter permission, posting, and opening the resume link on click |
| View changes | The editor picker, the spinning arc, the moon badge, the unread dot and the context menu items |

## 5. Errors

| Case | Message |
|---|---|
| No CLI found | "Claude command line not found" |
| Signed out (`Not logged in` in output) | "Not signed in: run `claude auth login`" |
| `claude_code_version_too_old` | "Claude command line too old: update the Claude app" |
| Exit without a `result` | "Run ended unexpectedly" |
| 10 minutes reached | "Timed out" |
| Folder missing | The existing "Folder missing" label |

- Unparseable output lines are skipped.
- `~/Library/Logs/ClaudePanel.log` gets one line per run: time, button name, session id,
  outcome, duration and the refused tool names. The answer text is never logged.

## 6. Testing

Unit tests:

- the policy: action names, path prefixes, `../`, symlinks, `~/.claude`, missing paths, unknown
  tools
- `StreamProtocol` against fixtures captured from the 25/11 runs
- version comparison in `CLILocator`
- the `autoSend` → `PressMode` migration and round-trip
- `RunSummary` text

On-screen checklist:

- A Granola count notifies, and the click opens the session in Claude.
- A "create a file" prompt is blocked, the count is shown, and no file appears.
- Stop run works.
- Two buttons run at once.
- Quitting mid-run leaves no `claude` process behind.
- An existing auto-send button still auto-sends.
- The first-run notification permission prompt appears.
- A `/skill` prompt in the background runs that skill.
