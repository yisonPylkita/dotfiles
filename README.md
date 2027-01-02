# dotfiles

Run setup from this checkout on macOS or Ubuntu 26.04 LTS:

```sh
bash ./new.bash
bash ./new.bash --gui
bash ./new.bash --gui --dufs
bash ./new.bash --warp
```

The default setup works over SSH. The system package manager installs Zsh, Python and the build toolchain; Rust comes from rustup. Mise manages Starship, ripgrep, lsd, bat, Zellij, jq, fzf, Neovim, git-lfs, uv, Node.js, OpenCode, bottom and chrome-devtools-mcp. The default setup also links the editor, shell and terminal AI configuration.

| Command | Additions to the default setup |
| --- | --- |
| `bash new.bash` | None |
| `bash new.bash --gui` | Ghostty, the Nerd Font, AI Chrome browser integration and, on macOS, mpv with default video associations |
| `bash new.bash --dufs` | The dufs file server on macOS and Ubuntu, installed through Mise |
| `bash new.bash --warp` | The Cloudflare WARP client on macOS and Ubuntu, installed without registration or connection |
| `bash new.bash --gui --dufs --warp` | All of the above |

The flags are independent and additive. Rerunning setup without a flag neither checks nor reinstalls that flag's additions, and never removes them.

### Cloudflare WARP with --warp

`--warp` installs the Cloudflare WARP client only: the `cloudflare-warp` Homebrew cask on macOS or the official Cloudflare apt repository and `cloudflare-warp` package on Ubuntu. It does not register, log in, connect, or change DNS. Register manually with the WARP app or `warp-cli --accept-tos registration new`, then connect with `warp-cli --accept-tos connect`. Omitting the flag leaves any existing WARP installation and service untouched.

### dufs file server with --dufs

`--dufs` links the opt-in Mise fragment `.config/mise/conf.d/10-dotfiles-dufs.toml`, so Mise installs `github:sigoden/dufs`; Mise is the only installation method for dufs. Setup then enables a service that serves `~/Downloads/dufs` on all IPv4 interfaces without authentication: the `local.dotfiles.dufs` LaunchAgent on macOS or the `dufs.service` systemd user service with lingering enabled on Ubuntu. Anyone who can reach the port can search and download files, including ZIP archives without compression. The port defaults to `8010`. Set `DUFS_PORT` when running setup to override it. Omitting the flag leaves any existing installation and service untouched.

### Remote bootstrap commands

```sh
bash <(curl -fsSL https://yisonpylkita.github.io/new.bash)
bash <(curl -fsSL https://yisonpylkita.github.io/new.bash) --gui
bash <(curl -fsSL https://yisonpylkita.github.io/new.bash) --gui --dufs
bash <(curl -fsSL https://yisonpylkita.github.io/new.bash) --warp
```

Setup links tracked files individually and backs up any displaced files under `${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/backups/` with their original path structure. It is safe to rerun. A clean rerun is the final check after changing setup or tracked configuration.

## Managed configuration

- Tracked configuration is symlinked from this checkout into home directories.
- Private local files are created if missing: `~/.zsh_local`, `~/.zshenv_local`, and `~/.config/dotfiles/setup.local.bash`.
- `~/.config/ai/AGENTS.local.md` is appended to `~/dotfiles/ai/AGENTS.md` to build `~/.config/ai/AGENTS.md`, which `~/.claude/CLAUDE.md` and `~/.config/opencode/AGENTS.md` link to. Rerun `bash ./setup-config.sh` after editing either source.
- The `system-audit` skill is linked for OpenCode, Claude Code, and Codex.

## Mise and daily commands

Managed CLI tools are declared in `.config/mise/conf.d/00-dotfiles.toml` and installed through Mise. Opt-in flags may link additional fragments such as `.config/mise/conf.d/10-dotfiles-dufs.toml`. Edit those fragments and rerun setup to add a tool. Installed fragments must be symlinks to this checkout's tracked files; setup refuses to replace unrelated fragments.

| Command | Behavior |
| --- | --- |
| `update_tools` | Upgrade dotfiles-managed Mise tools only. |
| `update_tools --dry-run` | Show what would change. |
| `update_rust` | Update the stable rustup toolchain. |
| `rustup-report` | Show installed Rust toolchain disk usage. |
| `sau` | Update the OS, stable Rust and managed CLI tools in order. |

Setup links the helpers into `~/.local/bin/`. Updates run only when invoked. `sau` stops on the first failure and propagates its status.

### Rust and Python projects

Interactive Zsh activates mise on directory changes. Setup leaves existing direnv installations in place and skips installing direnv on fresh machines. The direnv hook runs only if mise is unavailable. For a trusted legacy project that still needs `.envrc`, run `direnv exec . <command>`.

For Rust, put the project's toolchain pin in `rust-toolchain.toml`. Rustup selects it automatically. For Python, run `uv sync` in a uv project or `uv venv` to create a standalone environment. To activate that environment and load an optional dotenv file, put these lines in the project's `mise.toml`.

```toml
[env]
_.python.venv = ".venv"
_.file = ".env"
```

Keep only the lines the project needs. Review the configuration and run `mise trust` at the project root. Opening a shell in the project or entering any subdirectory loads the environment. Leaving restores the previous values. Keep `.venv/`, `.env` and any private `mise.local.toml` overrides out of Git.

## Browser tools

Agent Chrome tooling lives in its own repository at `~/ai-chrome`. `new.bash --gui` requires a clean `main` checkout with the expected `yisonPylkita/ai-chrome` origin, fast-forwards it when behind, and stops setup for manual resolution of local changes, local commits, divergent history, other branches, or Git errors. After provisioning and OpenCode setup it runs `bash ~/ai-chrome/setup.sh`, which installs and registers the Chrome DevTools MCP server and skills. Setup without `--gui` and `update_tools` do not touch `~/ai-chrome`. See `~/ai-chrome/README.md` and `~/ai-chrome/BROWSER.md`.

## Validation

GitHub Actions runs lightweight ShellCheck, shell syntax, Zsh syntax, JavaScript syntax, and the behavioral shell tests in `tests/run-tests.sh`. Secret scanning stays enabled.

The OpenCode `deepseek-pricing` plugin adds a DeepSeek pricing badge to prompt footers. Its holiday schedule lives in `opencode/plugins/deepseek-pricing/schedule.mjs`.
