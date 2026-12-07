# Widgets from background runs, shown in the panel (parked)

Date: 07/12/2026
Status: **parked, not started.**

> **This is a rough structure, not a plan.** It records an exploratory conversation, so expect the
> approach and estimates to change when this is picked up. Re-check every item against the Claude
> app and the panel code at the time: both may have moved on.

## The problem

Kai's transcript-processing prompts end by rendering an interactive checklist with `show_widget`.
Those prompts must run in the background, but background runs can't show a widget:

- **`show_widget` and `read_me` belong to the Claude app.** The app defines them in its own code
  (`app.asar`) and serves them only to sessions it starts itself. They aren't a separate server the
  command-line Claude could load.
- **Background runs don't load them.** Checked 07/12/2026: the bundled CLI's `mcp list` shows
  Kai's claude.ai connectors and no `visualize` server.
- **The read-only rule would refuse `show_widget` anyway,** because "show" isn't a read verb.
- **The buttons need a chat.** The widget's buttons use `sendPrompt`, and its ticks use
  localStorage. Both only work inside the app's chat.

Copying the app's tool code or guide out of `app.asar` is ruled out: it's Anthropic's internal code,
and app updates would break it.

## What works today (chosen for now)

The background run does the slow part: meetings, memory checks, the "already done?" searches and
the drafts. It ends with the checklist as Markdown, with drafts in code blocks, and "Reply 'show
widget' to render this." Kai opens it from the notification and replies, and the app session draws
the widget.

Untested: whether a session imported from a background run gets the app's widget tool on the
follow-up. It's expected to, since it becomes a normal app session.

## The parked idea: the panel provides its own widget tools

The command-line Claude can use tools served by the program that launched it. This is how the app
gives its sessions `show_widget`. The bundled CLI supports it: `mcp_message`, `sdkMcpServers` and
`--mcp-config` all appear in it. The panel already holds the run's input and output, so it could
serve two tools of its own:

- **`read_me`:** the panel's own guide, covering its colour variables, dark mode, and button and
  storage rules.
- **`show_widget`:** receives the widget HTML and stores it with the run.

The notification would then open the widget in a panel window instead of in Claude. Prompts
barely change, because the tool names match.

## What it would take

1. **Probe first.** The messages a launching program uses to serve its own tools are undocumented.
   Confirm with a live probe that a plain stdio host can serve tools this way, as was done for the
   permission answering. Fallback: a small separate helper program passed with `--mcp-config`,
   which is documented.
2. **A widget window** (WKWebView) that keeps ticks between opens.
3. **Lock the window down. This is the main risk.** The widget code is written by a run that read
   meeting content, so the window must have:
   - no network (CSP plus a content block list)
   - no file access
   - a narrow script bridge

   Otherwise a widget steered by a meeting could send data out, which would undo the read-only
   design.
4. **The buttons:**
   - **Copy** works through the panel's own clipboard bridge.
   - **"Make Gmail draft", Revise and Reviewer-check** write, so they can't run in the background.
     Likely answer: open the session in Claude and copy the request to the clipboard, ready to
     paste. Decide this when the work is picked up.
5. **Theming:** the panel's own colour variables for light and dark mode, described in `read_me`.
6. **The read-only rule:** an explicit allowance for the panel's own two tools, which only display.
   They must not go through the verb rule.
7. **Reopening:** Open last result reopens the widget, so the HTML is stored per run.

## Limits

- **The widget only shows in the panel.** Opening the session in Claude shows the tool call, not
  the widget.
- **Writes still happen in the follow-up in the app,** as for every background run.

## Rough effort (to re-estimate)

About 2 to 3 days with tests and a security review, after a short probe.

Related parked notes: `2026-11-30-background-write-access.md`, `2026-11-26-team-sharing.md`.
