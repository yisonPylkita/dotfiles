# dotfiles

Run setup from this checkout on macOS or Ubuntu 26.04 LTS:

```sh
bash ./new.bash
bash ./new.bash --gui
```

The bare command installs a minimal terminal environment: Zsh, Git, curl, jq, tmux, htop, and the shared shell configuration.

`--gui` also installs Mise and its six managed CLI tools (Starship, ripgrep, lsd, bat, GitUI, Zellij), Node/fnm, Rust, Neovim, fzf, Python/uv, OpenCode, the Chrome DevTools MCP/CLI and skills, Ghostty, and the Nerd Font. The remote bootstrap URLs are:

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

Managed CLI tools are declared in `.config/mise/conf.d/00-dotfiles.toml` and installed through Mise. Edit that fragment and rerun setup to add a tool.

| Command | Behavior |
| --- | --- |
| `update_tools` | Upgrade dotfiles-managed Mise tools only. |
| `update_tools --dry-run` | Show what would change. |
| `update_rust` | Update the stable rustup toolchain. |
| `rustup-report` | Show installed Rust toolchain disk usage. |
| `sau` | OS update, then stable Rust update, then CLI update. |

The helpers live in `~/.local/bin/` and are linked by `--gui` setup. `dotfiles-cli-update` and `dotfiles-rustup-update` can also be called directly. Updates run only when invoked.

## Browser tools

Agent Chrome tooling lives in its own repository at `~/ai-chrome`. `new.bash --gui` clones it when missing and runs `bash ~/ai-chrome/setup.sh`, which installs and registers the Chrome DevTools MCP server and skills. See `~/ai-chrome/README.md` and `~/ai-chrome/BROWSER.md`.

The OpenCode `deepseek-pricing` plugin adds a DeepSeek pricing badge to prompt footers. Its holiday schedule lives in `opencode/plugins/deepseek-pricing/schedule.mjs`.
