# Agent Chrome

`ai-chrome` decides which Chrome instance an agent can use and when to start it.
Google's Chrome DevTools MCP server and CLI do the browser automation.
`ai-window` tracks which tabs belong to a task.

## Why this exists

The first version of `ai-window` used marker tabs to separate tasks in personal
Chrome (commit `78731fd`). Connecting with `--autoConnect` still meant approving
a debugging prompt on each connection. A debugging session could see personal
tabs, a new window could interrupt typing, and two projects could change each
other's login state. A fresh profile for every task would require signing in
over and over.

Commit `aa81904` moved automation to a dedicated Chrome profile per checkout.
Sign in there once and subsequent tasks can reuse that login until the site
expires it. Personal Chrome can stay open, with its own tabs and accounts.
The wrapper is useful when you want those guarantees across several projects
and tools. An MCP server alone can drive a page once it has a browser.

## Setup

On a desktop with Google Chrome installed, run `bash ./new.bash --gui` from
the dotfiles checkout. The minimal setup skips browser tooling. To rerun just
the browser setup with Node, npm and OpenCode already installed, use
`bash ~/dotfiles/bin/dotfiles-opencode-setup`.

Setup installs the global `chrome-devtools-mcp` package if needed and registers
`~/dotfiles/bin/ai-chrome mcp` in OpenCode and, when available, Codex. Existing
entries named `chrome-devtools` are preserved. Restart the client to pick up a
new registration. Check `codex mcp get chrome-devtools` or `opencode mcp list`
if the tools are missing.

Both interfaces use the installed executables from the same directory. This
keeps a new MCP session from fetching a different release via `npx`.
`AI_CHROME_MCP_VERSION` selects the version when setup needs to install the
package. Chrome includes DevTools and its debugging protocol. The MCP server
and CLI ship together in a separate npm package. GUI setup repairs a missing
installation and keeps an existing version. To upgrade both tools and refresh
the installed skills and client configuration, run

```sh
npm install --global chrome-devtools-mcp@latest
bash ~/dotfiles/new.bash --gui
npm list --global --depth=0 chrome-devtools-mcp
```

Replace `latest` with a version number to install a specific release. Restart
running clients when convenient so they pick up the new server.

## One task from start to finish

Run these commands from the same checkout as the agent. The first command is
read-only. Opening the task tab starts Chrome if needed.

```sh
~/dotfiles/bin/ai-chrome status
~/dotfiles/bin/ai-window --session checkout-form --open http://localhost:3000
~/dotfiles/bin/ai-window --session checkout-form --status
```

The helper creates a marker tab and records the browser target IDs it opens.
Use the marker and task URL to identify the task in the MCP page list. Use
the MCP `pageId` for subsequent operations. The helper's `tab_id` is a Chrome
target ID and cannot be substituted for an MCP page ID. Avoid printing other
tabs' titles and URLs.

For scripted work use `~/dotfiles/bin/ai-chrome cli <command...>`. It connects
a profile-specific CLI daemon to the same Chrome instance. The daemon stays
available between commands so page IDs and request history remain available.
Choose one interface per tab so two clients do not race to change the page.

When finished, close the task's tabs. The wrapper stops Chrome when the final
session exits and no other task-owned or unowned tabs need to remain open. For
a CLI-only profile with no open task or unowned tabs, it keeps Chrome and the
CLI daemon alive for ten minutes after the last command so a short command gap
does not discard page IDs.

```sh
~/dotfiles/bin/ai-window --session checkout-form --close
~/dotfiles/bin/ai-chrome stop
```

Closing a task does not close tabs opened independently of `ai-window`.
Automatic cleanup preserves task-owned tabs until their session is closed and
preserves unowned tabs. Stopping Chrome ends **every session using that
profile** and closes its CLI daemon and debugging port. The profile remains on
disk.

## How isolation works

- **Checkout.** The nearest directory containing a `.git` file or directory
  determines the profile. Outside Git the current directory is used. A hash of
  the full path distinguishes checkouts with the same name. Different profiles
  have separate Chrome processes, cookies, extensions and ports.
- **Worktrees.** Linked Git worktrees get separate profiles by default.
  Set `AI_CHROME_PROFILE_SCOPE=repository` for both the MCP process and shell
  helpers to reuse the main checkout's profile. This also shares tabs and
  logout actions. Separate clones still get separate profiles. Switching
  scope leaves existing profiles in place and does not migrate credentials.
- **Task.** Sessions within one profile share all browser storage and can
  reach each other's tabs. Markers help avoid mistakes. They provide no
  access control. Use distinct `--session` names for concurrent tasks.
  Otherwise the helper uses the first available ID from `OPENCODE_SESSION_ID`,
  `CODEX_SESSION_ID`, `CODEX_THREAD_ID`, `CLAUDE_SESSION_ID` or `AI_SESSION_ID`.
  The fallback is the parent process ID, which changes across shells.

## Why a local proxy?

An agent can initialize all its MCP servers even for a terminal-only task.
Launching Chrome at that point would create idle browser windows for projects
that never use them. The MCP wrapper supplies a temporary loopback address
immediately. The first DevTools connection starts or reuses Chrome. Concurrent
connections share the startup work, and later connections can rediscover Chrome
after a restart. The CLI and `ai-window --open` need a browser immediately and
skip the proxy.

Chrome chooses a free debugging port. The wrapper checks the port and browser
WebSocket path in the profile's `DevToolsActivePort` against the live response
before attaching. The launch lock stays in place until the first window
exists. Otherwise two clients can each see an empty browser and create a
window. A separate lock per task keeps simultaneous opens and closes from
overwriting the list of tabs that cleanup needs.

Chrome starts with `--no-startup-window`, then the helper creates a visible
window in the background through the Chrome DevTools Protocol. MCP uses
`--backgroundNewPages` and `--pageIdRouting` so the agent can target a page
without bringing it to the front.

Keep the debugging endpoint on loopback. A local process with access to it
can control signed-in pages. Page content and screenshots may reach the model
provider even with network header redaction enabled. Never point the helper at
a personal profile or copy cookies into it. Handle sign-in, permission dialogs
and CAPTCHAs yourself. See [the browser workflow](../BROWSER.md) for the full
operating rules.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Missing login or marker | Compare `ai-chrome status` in both environments. Check the workspace, profile key, worktree scope and session name. |
| Wrong working directory | Set `AI_CHROME_WORKSPACE` to the checkout path in both environments. An explicit `AI_CHROME_PROFILE_KEY` overrides automatic selection. |
| Chrome cannot start | Check `AI_CHROME_BIN` and the profile's `chrome.log`. Use a desktop session with Chrome installed. |
| CLI and MCP behave differently | Check that `chrome-devtools-mcp` and `chrome-devtools` are installed together on the client's PATH. Restart the client after updating them. |
| Other tasks are active | Close only your own session. Leave the shared Chrome process running. |

The default directories follow `XDG_DATA_HOME`, `XDG_STATE_HOME` and
`XDG_CACHE_HOME` respectively.

- `~/.local/share/ai-chrome/profiles/<key>/` holds the Chrome profile and metadata.
- `~/.local/state/ai-chrome/profiles/<key>/` holds the log, launch lock and CLI state.
- `~/.cache/ai-windows/<key>/` holds session markers and tracked tab IDs.

## Maintenance

[The entry point](../../bin/ai-chrome) dispatches commands.
[profile.cjs](profile.cjs) selects storage, [browser.cjs](browser.cjs) manages
Chrome and its debugging connection, [sessions.cjs](sessions.cjs) tracks tabs,
[lock.cjs](lock.cjs) coordinates processes, [lifecycle.cjs](lifecycle.cjs) tracks
profile users, and [reaper.cjs](reaper.cjs) handles idle and stale owners.
[devtools.cjs](devtools.cjs) connects the two Google tools. Run
`node --test tests/ai-chrome.test.cjs tests/ai-chrome-lifecycle.test.cjs` from
the dotfiles root to check the wrapper with temporary profiles and local test
servers.

## Upstream status and when to retire the wrapper

**Last checked 17 December 2026.** We support only the latest stable Google
Chrome. Chrome and DevTools MCP ship independently. Check both releases
and repeat the relevant workflow without the helper. Once it passes on
Stable, remove the workaround without keeping a fallback for older Chrome
versions. Retire the wrapper when upstream covers all the workflows below.

The last local run used [Chrome Stable 159.0.8154.113][stable] on macOS and
DevTools MCP/CLI 1.16.0. [MCP 1.17.0][mcp-117] shipped on 17 December with a fix for
[connections that get stuck after an unanswered prompt][handshake]. It lets
a later call retry. Chrome 159 still asks for approval on each new `--autoConnect`
connection.

### Reconnecting without repeated approval

Developers [reported interruptions on every client restart][consent] and
asked for [time-limited approval][bounded] or [a trusted client per profile][trusted].
The [maintainers recommended a dedicated profile][dedicated] because debugging
a personal browser exposes its signed-in state. Chrome also
[restricts debugging switches on the default profile][security].

| Upstream change | Status on 17 December 2026 |
| --- | --- |
| [Explain reconnections in the approval dialog][dialog] and [issue a token after approval][issue-token] | Merged into Chromium on 16 December. The first connection still needs approval. |
| [Expire approvals after inactivity][expiry] | Merged. The 30-minute timer starts when the last debugging connection closes. Sleep counts. Stopping the debugging server revokes the tokens. |
| [Enable the feature by default][enable] | Merged on the [Chrome 162 development line][version]. [Stable is scheduled for 2 February 2027][schedule]. That date does not guarantee rollout. |
| [Reuse tokens in DevTools MCP][client] | Under review. The proposed cache lives in memory, so restarting the MCP process loses it. |

**What to retest.** Reconnect a running client, restart the agent, then restart
Chrome. Check each case separately. Keep the dedicated profile and loopback
connection while unattended recovery still requires another approval or
exposes personal tabs. A remembered debugging grant does not isolate logins.

### Background tabs and parallel agents

| User feedback | What upstream provides | What still needs the wrapper |
| --- | --- | --- |
| [New tabs interrupted typing][focus] when several agents shared a visible browser. | [Deferred focus emulation][defer] and [`--backgroundNewPages`][background-pr] in [MCP 1.14][background] let us enforce background tabs. | Start the first visible window in the background. Verify that startup, clicks and typing leave the foreground app unchanged. |
| [Agents needed independent page selection][routing] and could [access each other's tabs][sessions]. | [Page IDs][overview] direct commands to a tab. [Isolated contexts][contexts] separate storage. Neither enforces ownership. | Track task tabs within a signed-in profile. Five simultaneous opens for one task must produce one marker and leave zero extra tabs after cleanup. Other tasks must stay usable. |
| [Fresh profiles lost existing logins][logins] across worktrees. | [Maintainers recommend persistent directories per worktree][worktrees] and declined copying live profiles. | Select the directory automatically for both MCP and CLI. Verify independent logins across checkouts, persistence after restart and explicit sharing across linked worktrees. |
| [Parallel clients competed for one browser][parallel]. | MCP and CLI can attach to a running instance. They still need a way to find the right browser for each checkout. | Start Chrome only on first use, coordinate startup and rediscover the port after restart. Six concurrent starts must produce one process and one window. |

Chromium has also merged [tab tracking by
browser target][tab-target] and [on-demand loading of discarded tabs][unloaded].
When these reach MCP, verify that listing pages leaves discarded tabs asleep
and that cleanup still finds the right tabs.

The [external authentication helper proposal][auth-helper] closed without
merging. Continue signing in directly in each dedicated profile.

### Where to check next

The team [moved development and issue tracking][migration] to Chromium.
Follow the [DevTools for agents source][source], [release notes][releases]
and [Chromium issue tracker][tracker]. The original discussions continue in
[approval persistence][approval-tracker] and [parallel browser sessions][session-tracker].
On each review, update the date, tested versions and remaining gaps. Remove
resolved workarounds and their tracking entries together.

[stable]: https://chromereleases.googleblog.com/2026/12/stable-channel-update-for-desktop_01147941507.html
[mcp-117]: https://github.com/ChromeDevTools/chrome-devtools-mcp/releases/tag/chrome-devtools-mcp-v1.17.0
[handshake]: https://issues.chromium.org/issues/594569813
[consent]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/825
[bounded]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/825#issuecomment-4622523683
[trusted]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/825#issuecomment-6394858926
[dedicated]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/825#issuecomment-3800124123
[security]: https://developer.chrome.com/blog/remote-debugging-port
[dialog]: https://chromium-review.googlesource.com/c/chromium/src/+/8974587
[issue-token]: https://chromium-review.googlesource.com/c/chromium/src/+/8714122
[expiry]: https://chromium-review.googlesource.com/c/chromium/src/+/8980662
[enable]: https://chromium-review.googlesource.com/c/chromium/src/+/8980353
[version]: https://chromium.googlesource.com/chromium/src/+/4df90c29b51d4b0f88460c8387436aa93bf2e311/chrome/VERSION
[schedule]: https://chromiumdash.appspot.com/fetch_milestone_schedule?mstone=162
[client]: https://chromium-review.googlesource.com/c/devtools/devtools-frontend/+/9000208
[focus]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/2856
[defer]: https://github.com/ChromeDevTools/chrome-devtools-mcp/pull/3230
[background-pr]: https://github.com/ChromeDevTools/chrome-devtools-mcp/pull/3539
[background]: https://github.com/ChromeDevTools/chrome-devtools-mcp/releases/tag/chrome-devtools-mcp-v1.14.0
[routing]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/1019
[sessions]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/3070#issuecomment-7397782766
[contexts]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/926
[overview]: https://developer.chrome.com/blog/chrome-devtools-agentic-era-2026
[logins]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/3020
[worktrees]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/3020#issuecomment-6337739690
[parallel]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/3070
[tab-target]: https://chromium-review.googlesource.com/c/devtools/devtools-frontend/+/8997675
[unloaded]: https://chromium-review.googlesource.com/c/devtools/devtools-frontend/+/8977626
[auth-helper]: https://github.com/ChromeDevTools/chrome-devtools-mcp/pull/3289
[migration]: https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/3648
[source]: https://chromium.googlesource.com/devtools/devtools-frontend/+/main/for_agents/
[releases]: https://github.com/ChromeDevTools/chrome-devtools-mcp/releases
[tracker]: https://issues.chromium.org/issues?q=componentid%3A2369434
[approval-tracker]: https://issues.chromium.org/issues/481052414
[session-tracker]: https://issues.chromium.org/issues/572467766
