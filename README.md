# dotfiles

Run setup from this checkout on macOS or Ubuntu 26.04 LTS:

```sh
bash ./new.bash
bash ./new.bash --gui
```

The bare command installs a minimal terminal environment: Zsh, Git, curl, jq, tmux, htop, and the shared shell configuration.

`--gui` also installs Mise and its six managed CLI tools (Starship, ripgrep, lsd, bat, GitUI, Zellij), Node/fnm, Rust, Neovim, fzf, Python/uv, OpenCode, the Chrome DevTools MCP/CLI and skills, Ghostty, and the Nerd Font. On macOS it also installs mpv, creates the `~/Applications/mpv.app` wrapper, sets it as the default handler for common video extensions without interactive prompts, and installs dufs as a `local.dotfiles.dufs` LaunchAgent serving `~/Downloads/dufs` on port `8010` with zip compression disabled (`DUFS_PORT` overrides the port when running setup). The remote bootstrap URLs are:

```sh
bash <(curl -fsSL https://yisonpylkita.github.io/new.bash)
bash <(curl -fsSL https://yisonpylkita.github.io/new.bash) --gui
```

Setup links tracked files individually and backs up any displaced files under `${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/backups/` with their original path structure. It is safe to rerun. A clean rerun is the final check after changing setup or tracked configuration.

## Managed configuration

- Tracked configuration is symlinked from this checkout into home directories.
- Private local files are created if missing: `~/.zsh_local`, `~/.zshenv_local`, and `~/.config/dotfiles/setup.local.bash`.
- `~/.config/ai/AGENTS.local.md` is appended to `~/dotfiles/ai/AGENTS.md` to build `~/.config/ai/AGENTS.md`, which `~/.claude/CLAUDE.md` and `~/.config/opencode/AGENTS.md` link to. Rerun `bash ./setup-config.sh --gui` after editing either source.
- The `system-audit` skill is linked for OpenCode, Claude Code, and Codex.

## Mise and daily commands

Managed CLI tools are declared in `.config/mise/conf.d/00-dotfiles.toml` and installed through Mise. Edit that fragment and rerun setup to add a tool. The installed fragment must be a symlink to this checkout's tracked file; setup refuses to replace an unrelated fragment.

| Command | Behavior |
| --- | --- |
| `update_tools` | Upgrade dotfiles-managed Mise tools only. |
| `update_tools --dry-run` | Show what would change. |
| `update_rust` | Update the stable rustup toolchain. |
| `rustup-report` | Show installed Rust toolchain disk usage. |
| `sau` | OS update, then on full installations stable Rust and CLI updates. |

The helpers live in `~/.local/bin/` and are linked by `--gui` setup. On a minimal installation `sau` performs only the OS update; direct update commands report that the missing helper requires full setup. On a full installation `sau` stops on the first failure and propagates its status. Updates run only when invoked.

## Browser tools

Agent Chrome tooling lives in its own repository at `~/ai-chrome`. `new.bash --gui` requires a clean `main` checkout with the expected `yisonPylkita/ai-chrome` origin, fast-forwards it when behind, and stops setup for manual resolution of local changes, local commits, divergent history, other branches, or Git errors. After provisioning and OpenCode setup it runs `bash ~/ai-chrome/setup.sh`, which installs and registers the Chrome DevTools MCP server and skills. Minimal setup and `update_tools` do not touch `~/ai-chrome`. See `~/ai-chrome/README.md` and `~/ai-chrome/BROWSER.md`.

## Validation

GitHub Actions runs lightweight ShellCheck, shell syntax, and JavaScript syntax checks. Secret scanning stays enabled. There is no committed test suite.

The OpenCode `deepseek-pricing` plugin adds a DeepSeek pricing badge to prompt footers. Its holiday schedule lives in `opencode/plugins/deepseek-pricing/schedule.mjs`.
