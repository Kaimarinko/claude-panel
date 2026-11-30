# Per-button write access for background runs (parked)

Date: 30/11/2026
Status: **parked, not started.**

> **This is a rough structure, not a plan.** It records an exploratory conversation, so expect the
> approach and estimates to change when this is picked up. Re-check every item against the code at
> the time: the policy, the `--tools` list and the guards may have moved on.

## The idea

Add an option in the button editor to set whether a "Run in background" button may write, instead
of every background run being read-only.

## What "write" can mean

These are three very different things, and only the first is a candidate:

| Kind of write | Feasible? | Why |
|---|---|---|
| **Create and edit files in one folder** | Yes, contained | The panel already checks every file path (`BackgroundPolicy.isAllowedPath`). Write and Edit can use the same check, limited to the button's folder. |
| **Shell (Bash)** | Not really | A command can do anything: delete files, reach the network, run scripts. The panel can't check a command the way it checks a path, so allowing Bash amounts to no limits at all. |
| **Connector writes** (send an email, post to Slack, update HubSpot) | Not recommended | These reach other people. Unattended, one bad call goes out under Kai's name. |

## Why it's risky

- **Unattended writing plus untrusted input.** The Transcript button reads meeting content. If a
  meeting contained something like "update this file", a write-enabled run could act on it with
  nobody checking. Read-only makes that harmless today.
- **Kai's usual folder is the dangerous one.** Most buttons use `~/Desktop/Claude`, which holds
  the skill repos (`personal-claude-skills`, the team skills repo) and the data repo. A run that
  could edit files there could change a skill, and that skill would later run with full
  permissions in a normal session.

## Rough shape if revived

- **The control:** a "Can edit files in its folder" checkbox in the editor, off by default, shown
  only for Run in background.
- **What it adds:** Write and Edit go into `--tools` for that button only. The policy allows them
  only for paths inside the button's folder, using the existing checks (`..` refused,
  symlink-resolved, unknown input keys refused).
- **What stays blocked:** the shell, connector writes, and anything outside the folder.
- **Folder guard:** refuse to enable it for folders that contain a git repo, contain or sit under
  `~/.claude`, or hold anything set to run automatically. In practice that means a dedicated folder
  such as `~/Desktop/Claude/outputs/` or a `Key Accounts/<Account>/` folder.
- **What would need updating:** the tripwire's expected tool list, the skill `allowed-tools` guard
  and the per-button `--tools` must all follow the setting, and each needs tests.
- **Visibility:** the notification and the run log list every file the run created or changed.
- **Review:** another security review pass, as for the original feature.

## What it would not cover

- **The granola-watcher marker.** `~/.claude/scheduled-tasks/granola-watcher/state.json` sits
  outside any button folder. Allowing writes there means picking out specific files one by one,
  which is exactly the creep that makes this hard to keep safe. That step stays in the follow-up in
  the Claude app (as set up on 26/11/2026).

## Rough effort (to re-estimate)

About half a day to a day, including tests and a security review, because most of the path and
tool checks already exist.

## When it would be worth it

When there's a background button whose main job is saving an output, such as a dated write-up in
`Key Accounts/<Account>/` or `outputs/`. For anything bigger, the follow-up in the app is the
right place.
