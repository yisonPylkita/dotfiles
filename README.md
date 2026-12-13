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
server in the global OpenCode configuration with `--autoConnect`. It seeds
`~/.config/cd4a/config.json` so CLI daemon starts attach to the running browser
instead of launching an isolated one, links the generated
`~/.config/ai/AGENTS.md` into OpenCode, and installs the global `/web-debug`
command. The default server setup does not install or configure any of this.

Chrome access still needs a one-time user consent: enable remote debugging at
`chrome://inspect/#remote-debugging` in the profile you want agents to use,
keep that browser running, and approve Chrome's debugging dialog. Setup does
not approve it, open a browser, or expose a debugging port. The MCP server and
CLI reuse the existing profile; page data and screenshots reach the selected
model provider, so avoid sensitive tabs when working with untrusted models.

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
