# dotfiles

From this checkout, run the same setup on a fresh machine or rerun it to restore missing tools and align configuration:

```sh
bash ./new.bash
```

The setup supports macOS and Ubuntu 26.04 LTS, and configures Zsh only. By default it installs a minimal terminal environment: Zsh, Git, curl, jq, tmux, htop, and the shared shell configuration. It does not install developer runtimes, AI tools, browser automation, editors, or GUI applications.

Pass `--gui` to install the full interactive development environment: Node/fnm, Rust, Neovim, fzf, Zellij, Python/uv, the OpenCode AI CLI, the Chrome DevTools MCP/CLI and skills, Ghostty, and the Nerd Font. Both modes repair the links they own and can be rerun safely. After changing the setup or tracked configuration, rerun the matching mode; a clean rerun is the final acceptance check.

Ghostty installs from the Homebrew cask on macOS and from the official apt repository on Ubuntu 26.04.

The full setup installs `cargo-binstall-latest`, which finds the newest crate version that has a prebuilt binary for the current platform before invoking `cargo-binstall`. It also installs `rustup-report`, which shows the disk usage of every installed Rust toolchain and lists additional toolchains for manual review, excluding the stable channel and toolchains marked active or default. The report cannot infer project pins and never removes toolchains. It runs at the end of setup and after each `sau` update.

## Fork a Codex conversation in Zellij

On the Codex Mac, include `terminal_title = ["activity", "project-name", "thread-id"]`
under `[tui]` in `~/.codex/config.toml` and start or resume Codex. GUI setup
installs the shortcut and leaves this machine-specific setting alone.

Press **Ctrl+G → p → Shift+F** to fork the focused conversation into a pane
on the right. Both sessions use the same directory and checkout. Zellij
returns to locked mode. Keep the Codex title visible to Zellij. The shortcut
requires a running Codex pane and a unique match for its displayed thread ID
in the local Codex database. It does nothing if the ID is missing or ambiguous.

## Agent Chrome and OpenCode

The interactive `--gui` setup installs Chrome DevTools MCP and its CLI,
registers the browser wrapper for OpenCode (and Codex when installed), and
installs the OpenCode skills and `/web-debug` command. The wrapper gives each checkout a
persistent Chrome profile so agents can reuse logins without connecting to
personal Chrome. Browser startup waits until a task needs it.

See the [Agent Chrome README](ai/chrome/README.md) for the design, setup,
task tabs, optional login sharing across worktrees and troubleshooting.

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

## Managed configuration

Managed files are linked individually to this checkout, so unrelated files in configuration directories remain in place. Keep the checkout at its installed location, or rerun setup after moving it. Zsh paths follow `ZDOTDIR`, and XDG configuration links follow `XDG_CONFIG_HOME`.

A conflicting file or file symlink is moved into a private, timestamped backup under `~/.local/state/dotfiles` or `$XDG_STATE_HOME/dotfiles`; directory targets are refused. `manifest.tsv` records the original path, backup path, and original permission mode. Paths under `originals/` mirror their original locations. To restore an entry, remove its installed symlink, move the backup to its original path, and apply its recorded mode with `chmod` when present. Existing private overrides are copied into `private/`. Failed setup rolls back its changes; if restoration also fails, the backup is retained and its path is printed. Links to repository files that setup no longer provides are pruned on the next run. The current set is tracked in `~/.local/state/dotfiles/managed-links.tsv` or `$XDG_STATE_HOME/dotfiles/managed-links.tsv`.

The setup creates empty private `~/.zsh_local` and `~/.zshenv_local` files and `~/.config/dotfiles/setup.local.bash` when they are missing. It sources the hook after shared installs on every run.

Keep shared preferences in the tracked configuration. Put laptop-specific commands, work aliases, credentials, and optional tool paths in the ignored local files:

| Local file | Loaded by |
| --- | --- |
| `~/.zsh_local` | Interactive Zsh, after shared settings |
| `~/.zshenv_local` | All Zsh sessions, and again after login PATH setup; keep it quiet and idempotent |
| `~/.config/dotfiles/setup.local.bash` | Every setup run, for additional laptop-specific tooling; keep it safe to rerun |

Existing local files are never overwritten. Do not put secrets into the tracked configuration. `.zsh_local.example` shows the intended separation.

AI agent instructions follow the same split. The tracked `ai/AGENTS.md` holds the generic rules, and an optional, untracked `~/.config/ai/AGENTS.local.md` (or `$XDG_CONFIG_HOME/ai/AGENTS.local.md`) holds laptop-specific ones. With `--gui`, `dotfiles-ai-build` concatenates them into a read-only `~/.config/ai/AGENTS.md`, which `~/.claude/CLAUDE.md` and `~/.config/opencode/AGENTS.md` link to. Rerun it after editing either source file.

## System audit skill

The read-only `system-audit` skill lives at `ai/skills/system-audit/SKILL.md`.
GUI setup links the same file into `~/.config/opencode/skills/system-audit/`,
`~/.claude/skills/system-audit/`, and `~/.agents/skills/system-audit/` so
OpenCode, Claude Code, and Codex can all discover it. It only inspects the
machine and reports leftovers, caches, unused installs, and follow-ups; it
never removes or changes anything.

`sau` updates OS packages, the stable Rust channel, and the shared Rust CLI tools. Nightly, beta, and numbered project toolchains need manual management; check project pins before changing them. Its Rust update and report steps use `~/.cargo` and `~/.rustup` from the home directory, so project Cargo settings cannot redirect system-wide updates. `cargo-binstall-latest` selects the newest release with a prebuilt binary instead of compiling these tools locally. It prefers Homebrew's `cargo-binstall` when installed and invokes the binary directly, avoiding stale copies in `~/.cargo/bin` and unnecessary Rust toolchain activation.
