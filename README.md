# dotfiles

From this checkout, run the same setup on a fresh machine or rerun it to restore missing tools and align configuration:

```sh
bash ./new.bash
```

The setup supports macOS and Ubuntu 22.04, 24.04, and 26.04 LTS, and configures Zsh only. By default it installs a minimal terminal environment: Zsh, Git, curl, jq, tmux, htop, and the shared shell configuration. It does not install developer runtimes, AI tools, browser automation, editors, or GUI applications.

Pass `--gui` to install the full interactive development environment: Node/fnm, Rust, Neovim, fzf, Zellij, Python/uv, the AI CLIs (Codex, Pi, OpenCode), the Chrome DevTools MCP/CLI and skills, Alacritty, and the Nerd Font. Both modes repair the links they own and can be rerun safely. After changing the setup or tracked configuration, rerun the matching mode; a clean rerun is the final acceptance check.

The full setup installs `cargo-binstall-latest`, which finds the newest crate version that has a prebuilt binary for the current platform before invoking `cargo-binstall`. It also installs `rustup-report`, which shows the disk usage of every installed Rust toolchain and lists additional toolchains for manual review, excluding the stable channel and toolchains marked active or default. The report cannot infer project pins and never removes toolchains. It runs at the end of setup and after each `sau` update.

## OpenCode and browser tools

The AI and browser stack is installed only with `--gui`. That mode installs
OpenCode when it is missing, installs `chrome-devtools-mcp` globally
(including the `chrome-devtools` CLI), copies Google's official skills into
`~/.config/opencode/skills`, and registers the official `chrome-devtools` MCP
server in the global OpenCode configuration to run `~/dotfiles/bin/ai-chrome
mcp`. It seeds `~/.config/cd4a/config.json` with background page and telemetry
defaults for the CLI, links the generated `~/.config/ai/AGENTS.md` into
OpenCode, and installs the global `/web-debug` command. The default server
setup does not install or configure any of this.

With `--gui`, setup also links the auto-discovered `deepseek-pricing` plugin
into `~/.config/opencode/plugins/deepseek-pricing/`, adding a DeepSeek pricing
badge to both the home and session prompt footers. Off-peak shows the dot and
`50% off` label in the theme's success color, while peak shows the dot and
`normal` label in the theme's warning color alongside muted `DeepSeek`
branding. Peak pricing applies Monday through Friday 09:00-12:00 and
14:00-18:00 Beijing time (UTC+8; 01:00-04:00 and 06:00-10:00 UTC), excluding
Chinese public holidays; all other times, including full weekends and
holidays, are off-peak at 50% off, with start-inclusive and end-exclusive
boundaries. Full official State Council holiday periods are built in for 2026
and 2027, weekend make-up workdays remain off-peak, and years beyond 2027 fall
back to weekday/weekend rules. Update the ranges in
`opencode/plugins/deepseek-pricing/schedule.mjs` when the next State Council
schedule is published. See the [DeepSeek API pricing
documentation](https://api-docs.deepseek.com/quick_start/pricing).

`ai-chrome` starts a dedicated, visible Chrome instance per
repository/workspace on demand. The profile key comes from the Git repository
root (or the working directory outside Git), and persistent data lives under
`~/.local/share/ai-chrome/profiles/<profile-key>/profile`. Each Chrome instance
uses an ephemeral loopback debugging port discovered from its profile's
`DevToolsActivePort` file and launches without a startup window; its window is
created over CDP in the background. Attaching and page operations do not steal
focus or trigger Chrome's per-connection "Allow remote debugging?" prompt. The
wrapper passes `--backgroundNewPages` and `--pageIdRouting` to
`chrome-devtools-mcp`. The personal Chrome profile is never opened, copied, or
modified. `~/dotfiles/bin/ai-window` manages task-owned marker tabs in the
current workspace's agent Chrome window.

Multiple repositories can run simultaneously with separate Chrome processes,
windows, profiles, ports, cookies, and login state. Log in once in a
repository's agent Chrome window where needed; that repository's sessions reopen
with the same credentials after window closes, kills, and restarts. Sessions in
the same repository share that repository's profile and login state. Personal
Chrome logins and extensions are not shared, because Chrome requires
per-connection approval to expose the default profile. Setup does not open a
browser; the first MCP session in a workspace starts that workspace's agent
Chrome automatically. `~/dotfiles/bin/ai-chrome stop` closes only the current
workspace's instance and debugging port, and the CLI is run through
`~/dotfiles/bin/ai-chrome cli <command...>`. Page data and screenshots reach
the selected model provider, so treat the persistent agent profiles as
sensitive when working with untrusted models.

Managed files are linked individually to this checkout, so unrelated files in configuration directories remain in place. Keep the checkout at its installed location, or rerun setup after moving it. Zsh paths follow `ZDOTDIR`, and XDG configuration links follow `XDG_CONFIG_HOME`.

A conflicting file or file symlink is moved into a private, timestamped backup under `~/.local/state/dotfiles` or `$XDG_STATE_HOME/dotfiles`; directory targets are refused. `manifest.tsv` records the original path, backup path, and original permission mode. Paths under `originals/` mirror their original locations. To restore an entry, remove its installed symlink, move the backup to its original path, and apply its recorded mode with `chmod` when present. Existing private overrides are copied into `private/`. Failed setup rolls back its changes; if restoration also fails, the backup is retained and its path is printed. Links to repository files that setup no longer provides are pruned on the next run. The current set is tracked in `~/.local/state/dotfiles/managed-links.tsv` or `$XDG_STATE_HOME/dotfiles/managed-links.tsv`.

The setup creates empty private `~/.zsh_local` and `~/.zshenv_local` files and `~/.config/dotfiles/setup.local.bash` when they are missing. It sources the hook after shared installs on every run. With `--gui`, Pi JSON settings are copied as private files only when absent, so applications can update them without writing into this checkout.

Keep shared preferences in the tracked configuration. Put laptop-specific commands, work aliases, credentials, and optional tool paths in the ignored local files:

| Local file | Loaded by |
| --- | --- |
| `~/.zsh_local` | Interactive Zsh, after shared settings |
| `~/.zshenv_local` | All Zsh sessions, and again after login PATH setup; keep it quiet and idempotent |
| `~/.config/dotfiles/setup.local.bash` | Every setup run, for additional laptop-specific tooling; keep it safe to rerun |

Existing local files are never overwritten. Do not put secrets into the tracked configuration. `.zsh_local.example` shows the intended separation.

AI agent instructions follow the same split. The tracked `ai/AGENTS.md` holds the generic rules, and an optional, untracked `~/.config/ai/AGENTS.local.md` (or `$XDG_CONFIG_HOME/ai/AGENTS.local.md`) holds laptop-specific ones. With `--gui`, `dotfiles-ai-build` concatenates them into a read-only `~/.config/ai/AGENTS.md`, which `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, and `~/.config/opencode/AGENTS.md` link to. Rerun it after editing either source file.

`sau` updates OS packages, the stable Rust channel, and the shared Rust CLI tools. Nightly, beta, and numbered project toolchains need manual management; check project pins before changing them. Its Rust update and report steps use `~/.cargo` and `~/.rustup` from the home directory, so project Cargo settings cannot redirect system-wide updates. `cargo-binstall-latest` selects the newest release with a prebuilt binary instead of compiling these tools locally. It prefers Homebrew's `cargo-binstall` when installed and invokes the binary directly, avoiding stale copies in `~/.cargo/bin` and unnecessary Rust toolchain activation.
