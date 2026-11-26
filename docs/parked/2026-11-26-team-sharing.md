# Sharing Claude Panel with the team (parked)

Date: 26/11/2026
Status: **parked, not started.**

> **This is a rough structure, not a plan.** It records an exploratory conversation, so expect the
> approach, order and estimates to change when this is picked up again. Treat every item as a
> starting point to re-check, not a decision.

## Goal

Let teammates at work install and use Claude Panel on their own Macs, ideally without paying for an
Apple Developer ID certificate.

## Two ways to distribute it

### Option A: build from the repo (preferred for now, no Developer ID)

Each teammate builds the app on their own Mac from source, as Kai does today.

- **Why it works:** macOS only blocks apps that arrive by download, because those files are marked
  as coming from the internet. A `git clone` doesn't add that mark, and neither does an app built on
  the Mac itself, so a locally built panel opens without a warning.
- **The trade-off:** each person needs to paste one command into Terminal and wait a minute or two
  for the build.

### Option B: signed and notarised app (later, if it grows)

- An Apple Developer ID certificate (US$99 a year), ideally on the employer's Apple developer account
  rather than a personal one, because the app carries that name.
- Apple notarises each build, and it ships as a `.dmg`. `notarytool` is already on Kai's Mac (Command
  Line Tools), so no Xcode is needed.
- Teammates double-click to install. Updates are a new `.dmg` or, later, an auto-updater. IT could
  also push it to managed Macs.

### Not recommended: a pre-built unsigned app on the repo's release page

Downloaded unsigned apps are blocked. On recent macOS, getting past that means System Settings,
Privacy & Security, "Open Anyway", or removing the download mark with `xattr`. It works, but it trains
people to bypass macOS's security checks, which IT is unlikely to accept.

## Steps for Option A

1. **Repo access.** The repo is private on Kai's personal GitHub (`Kaimarinko/claude-panel`). Either:
   - add teammates as collaborators,
   - move the repo to the employer's GitHub organisation, or
   - make it public. This needs Kai's personal details cleaned out first: the spec, plan and README
     mention his settings, his Metabase rules and his folder layout.
2. **Command Line Tools.** Each person runs `xcode-select --install` once (a few GB, no Xcode). The
   project needs a recent Swift 6 toolchain, so check that teammates' versions build it.
3. **A one-step installer, `install.sh`.** It would:
   - clone the repo, or update it if it's already there;
   - check the tools are installed;
   - build and install to `~/Applications`.

   It should be able to skip the test run, which takes about 20 seconds and sometimes hits the known
   toolchain flake. Updating is `git pull && ./build.sh`, and could later become an "Update" item in
   the panel menu.
4. **A signing certificate per person, made automatically.**
   - Without one, each build gets a new signature, and macOS forgets Accessibility permission after
     every update, so auto-send would need re-approving each time.
   - The fix is Kai's current setup: a self-signed "Claude Panel Local" certificate, which `build.sh`
     already uses when it exists.
   - A small `make-cert.sh` would create one per person on first install. Adding it to their keychain
     may ask for their Mac password once.
   - Anyone who never uses auto-send can skip this.
5. **Code changes for any user** (see the next section).
6. **Pilot** with 2 or 3 colleagues before a wider rollout. Background runs could start switched off.

## Code changes needed for any user

These were found by searching the code for values tied to Kai (26/11/2026).

| Hard-coded now | Change for the team |
|---|---|
| Bundle id `com.kaimarinko.claudepanel` (Info.plist, LoginItem.swift, build.sh) | A neutral id, e.g. under the employer |
| Default folder `~/Desktop/Claude` (PanelButton.swift) | Ask for a default folder on first launch. Auto-send's "default folder only" rule follows that choice |
| Metabase `execute`/`retrieve` approved for background runs (AllowRuleGuard.swift) | A per-person setting, off by default. That exception was Kai's own call |
| Model `claude-opus-5-5` (BackgroundRunner.swift) | A setting, defaulting to whatever the team plan supports |
| Node found only under `~/.nvm` (CLIPaths.swift) | Also look in Homebrew and other common installs, or skip Node when no local tool server (like `metabase-mcp`) is used |
| Apple Silicon only (`arm64`) | Also build for Intel Macs, if anyone still has one. macOS 14 or later is required |
| Command-line sign-in done by hand (`claude auth login`) | A "Sign in for background runs" menu item that runs the bundled CLI's login, and a clearer "not signed in" message |
| README and docs written for Kai | General install and setup instructions |

## One-off setup for each person

- Claude desktop with the Code tab, on the team's plan
- Their own connectors connected in claude.ai
- Allow notifications (for background runs)
- Grant Accessibility access (only for auto-send)
- Sign in for background runs

## Risks and open questions

- **Undocumented parts of the Claude app.** Every feature depends on things Anthropic hasn't published:
  - the `claude://code/new` and `claude://resume` links
  - the bundled CLI's install path and its `.verified` marker
  - the stream-json message format the panel uses to answer permission requests

  Any Claude app update could break one of these. For one user that's a quick fix; for a team it's a
  support job. The supported route is Anthropic's Agent SDK (TypeScript or Python), which would mean
  shipping that runtime inside the app.
- **Security and IT review.** The panel runs an AI agent unattended with company connectors, and
  presses keys in other apps (auto-send). It should go past the employer's security or IT before it's shared.
  - The read-only rule refuses writes, and runs won't start if a setting would widen them.
  - The known risk carries over: a run that reads untrusted content, like an email, could be steered
    into a read call that sends data out.
- **Repo ownership.** A team tool would normally live in the employer's GitHub organisation. Kai chose a
  personal repo on purpose for now.
- **Untested with per-build signing:** notifications. So far they've only been tested with Kai's
  certificate.

## Nice to have for a team

- Export and import of button sets, so people can share a library of prompts, for example
  standard skill runs.

## Rough effort (to re-estimate)

| Scope | Estimate |
|---|---|
| Code changes in the table above | About 1 day |
| `install.sh` and `make-cert.sh` (Option A) | About half a day |
| Developer ID signing and notarisation (Option B), once a certificate exists | About half a day |
| Proper rollout: sign-in flow, settings screen, auto-update | A few more days, plus IT review time |

Suggested starting point when this is picked up: Option A with a 2 to 3 person pilot. It shows whether
people actually use the panel before anyone pays for signing or goes through IT review.
