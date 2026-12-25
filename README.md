# dotfiles

From this checkout, run the same setup on a fresh machine or rerun it to restore missing tools and align configuration:

```sh
bash ./new.bash
```

The setup supports macOS and Ubuntu 26.04 LTS, and configures Zsh only. By default it installs a minimal terminal environment: Zsh, Git, curl, jq, tmux, htop, and the shared shell configuration. It does not install developer runtimes, Mise, developer CLIs, AI tools, browser automation, editors, or GUI applications.

Pass `--gui` to install the full interactive development environment: Mise and the six Mise-managed CLIs (Starship, ripgrep, lsd, bat, GitUI, Zellij), Node/fnm, Rust, Neovim, fzf, Python/uv, the OpenCode AI CLI, the Chrome DevTools MCP/CLI and skills, Ghostty, and the Nerd Font. Both modes repair the links they own and can be rerun safely. After changing the setup or tracked configuration, rerun the matching mode; a clean rerun is the final acceptance check. The remote bootstrap URLs still work:

```sh
bash <(curl -fsSL https://yisonpylkita.github.io/new.bash)
bash <(curl -fsSL https://yisonpylkita.github.io/new.bash) --gui
```

Ghostty installs from the Homebrew cask on macOS and from the official apt repository on Ubuntu 26.04. Opening a shell never triggers Mise updates or startup downloads.

## Mise and the managed CLIs

Only `--gui` provisions Mise and the six managed CLI tools. They are declared once in the tracked global fragment [`.config/mise/conf.d/00-dotfiles.toml`](.config/mise/conf.d/00-dotfiles.toml):

```toml
[tools]
"aqua:starship/starship"  = "latest"
"aqua:BurntSushi/ripgrep" = "latest"
"aqua:lsd-rs/lsd"        = "latest"
"aqua:sharkdp/bat"        = "latest"
"aqua:gitui-org/gitui"    = "latest"
"aqua:zellij-org/zellij" = "latest"

[settings]
jobs = 8
fetch_remote_versions_cache = "1h"
minimum_release_age = "24h"
```

The Aqua recipes download native release assets for the current OS and architecture (for example `rg`, `gitui-mac.tar.gz`, and `gitui-linux-aarch64.tar.gz`). There is no Cargo backend, source-build fallback, QuickInstall auto-fallback, or local compilation for these six tools. Verification remains enabled; Aqua recipes use checksums, signatures, attestations, or provenance where the upstream and recipe provide them. The one-hour remote-version cache and 24-hour release-age hold-back are intentional for dated releases. `latest` is a request, not a lockfile pin, so an explicit update can move to the newest sufficiently aged release while repeat checks stay fast.

The fragment is linked to `${XDG_CONFIG_HOME:-$HOME/.config}/mise/conf.d/00-dotfiles.toml` (or an absolute `MISE_CONFIG_DIR` when set) using the same link and backup management as the other tracked configuration. It sorts first among global fragments, so an existing `~/.config/mise/config.toml` and later `conf.d` fragments keep precedence. Existing user settings such as `jobs`, `fetch_remote_versions_cache`, and `minimum_release_age` are respected, unrelated global tools are left alone, and the helper never rewrites your `config.toml`. A same-key user definition takes precedence with a warning; an alias/duplicate definition that would provide the same tool is rejected clearly before installation instead of overwriting anything. Setup still links its own fragment and never modifies unrelated configuration.

### Mise installation and updates

Mise itself is installed from a maintained prebuilt source and reused when a compatible version (at least 2026.12.0, including the required `mise upgrade --global --dry-run` behavior and settings) already exists:

- **macOS:** Homebrew's bottle with `brew install --force-bottle mise` (or `brew upgrade --force-bottle mise` when an older formula is present). `--force-bottle` refuses a silent source build if no bottle exists. Mise itself updates with `brew upgrade mise` or the normal OS update in `sau` (`brew update && brew upgrade`).
- **Ubuntu 26.04:** the official signed Mise APT repository `https://mise.jdx.dev/deb stable main`, using `/etc/apt/keyrings/mise-archive-keyring.asc` verified against the pinned SHA-256 of the official key and a matching `/etc/apt/sources.list.d/mise.list`. Repository setup and key installation are skipped when matching files already exist, and the package is never force-reinstalled. Mise itself updates with `sudo apt update && sudo apt install --only-upgrade mise` or the normal OS update in `sau` (`sudo apt update && sudo apt upgrade --yes`).

Setup runs `dotfiles-cli-install`, which calls `mise install` in a temporary isolated global scope for only the dotfiles-managed tools in the fragment. It uses Mise's state rather than `command -v` (which may find an old Cargo copy), reads the fragment through Mise's JSON config output instead of parsing TOML with AWK, and derives each expected executable name from the Mise registry (for example `aqua:BurntSushi/ripgrep` provides `rg`). Rerunning setup reports already-installed tools without downloading or replacing good binaries and rebuilds missing shims with `mise reshim` first. It repairs only a genuinely broken managed installation: the replacement is prepared in an isolated temporary Mise data/state directory, validated with `mise which --tool`, copied next to the existing installation, symlinks are rewritten back to the real data directory, the old directory is moved aside as a backup, and the replacement is verified before the backup is discarded. A failed download, registry lookup, or verification leaves or restores the previous installation and prints recovery guidance. The helper never asks Mise to force-reinstall in place, because that deletes the existing installation directory before a failed download can complete. If an upstream asset is temporarily missing, Mise fails with a nonzero status, existing working installations are kept, the missing tool is reported, and the error explains how to pin a known working release in the fragment. There is no silent downgrade.

The Mise discovery, compatibility, directory, path, managed-tool selection, and registry-command helpers live in `bin/dotfiles-mise-lib.sh` and are shared by `dotfiles-cli-install` and `dotfiles-cli-update`. `new.bash` keeps a small bootstrap copy of the Mise discovery/version check because it must locate or install Mise before a dotfiles checkout may exist (including when streamed from the remote setup URL); after setup links the checkout, the helpers use the shared library.

### Migration for an existing checkout

**Fresh machine (no checkout or dotfiles symlinks yet):** clone or copy this repository, then run full setup from it:

```sh
git clone https://github.com/yisonPylkita/dotfiles ~/dotfiles
cd ~/dotfiles
bash ./new.bash --gui
```

**Already-symlinked checkout:** if your home configuration already links to an existing `~/dotfiles` checkout (tracked in `$XDG_STATE_HOME/dotfiles/managed-links.tsv`), update that checkout in place or merge the migration branch into it, then rerun full setup from the same path:

```sh
cd ~/dotfiles
git status
git pull --ff-only
bash ./new.bash --gui
```

Keep setup pointed at the checkout that owns the existing symlinks. A linked Git worktree is useful for developing and isolating tests, but running setup from a different worktree path would redirect home configuration links to that worktree; the Mise fragment step refuses to replace a foreign or differently-targeted existing fragment. Merge the tested commit into the existing checkout path and rerun setup there instead. The live macOS and Ubuntu harnesses also use isolated HOME/XDG directories so they can test a worktree without touching home links.

Existing Cargo-installed binaries, Cargo metadata, and project pins are left untouched. `.zshenv` and `.zprofile` put Mise shims ahead of `~/.cargo/bin` when Mise is present, and `.zshrc` runs `mise activate zsh` once before Starship initialization and the `lsd` alias check. Interactive shells use the actual installed tool directories; noninteractive/login shells use shims; rustup's `cargo`/`rustc` proxies and other Cargo-installed tools remain available; minimal shells without Mise are unchanged. Starship initialization refuses to invoke a shim for a missing project pin, so opening a shell does not download tools.

Setup warns about duplicate old copies found on `PATH`. They are intentionally preserved so you can verify Mise first; setup and rollback never remove Cargo files. The obsolete Python `cargo-binstall-latest` resolver and its link are retired; setup unlinks only stale symlinks that are both recorded in the dotfiles managed-links manifest and point into this checkout. User files and unrelated symlinks are untouched. `cargo-binstall` itself remains available on the full profile as an explicit exception and is not uninstalled. For a future crate without upstream release assets, opt in manually with:

```sh
cargo-binstall --no-confirm --disable-strategies compile CRATE
```

`--disable-strategies compile` forbids local compilation, but `cargo-binstall` may still choose a prebuilt artifact from the third-party cargo-quickinstall build cache if the crate authors do not publish a matching asset. That cache is built by a separate project, not by the crate authors, so using that command is a trust decision; to require author-published artifacts only, also disable `quick-install` (`--disable-strategies compile,quick-install`) or configure `cargo.binstall_quickinstall = false`. This exception is never used for the six managed CLIs.

### Safe migration rollback

Use `setup-config.sh --rollback` instead of deleting tool installations or Cargo copies. It works with the same `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, `ZDOTDIR`, and absolute `MISE_CONFIG_DIR`/`MISE_DATA_DIR` settings as setup:

```sh
cd ~/dotfiles
bash ./setup-config.sh --rollback
```

Setup records one rollback operation under `$XDG_STATE_HOME/dotfiles/rollback-operation/`: exactly which links that operation newly created or replaced, the corresponding original backups, and snapshots of the prior `managed-links.tsv` and `profile` state. No-change reruns retain that record, and profile changes such as full → minimal do not discard it. Preexisting same-checkout symlinks are not recorded as changes and are preserved; replacing an original file or symlink still records its exact backup path, mode, and content digest.

Rollback reverses only that recorded operation and never searches historical `dotfiles-setup-*` directories. Before unlinking a link it validates the target directory and parent paths, exact expected source ownership, exact backup-to-target mapping under the recorded backup directory, backup type/content digest, and permission modes. It preserves user changes and ambiguous files with warnings; when prior state cannot be established it leaves those files and backups untouched and prints manual guidance. Failures and cleanup failures retain the operation state and unresolved backups for a retry. On success it restores the original `managed-links.tsv`/`profile` state (or removes them when they did not exist before the operation) and removes the recorded operation state. It never uninstalls Mise tools or packages and never deletes Cargo files, so project pins, unrelated configuration, and existing Cargo binaries remain intact. A second `--rollback` run is a safe no-op, and legacy state without a recorded operation is left untouched with manual guidance rather than guessed from historical backups. Backup directories under `$XDG_STATE_HOME/dotfiles/dotfiles-setup-*` remain available for inspecting originals.

Rollback reverses link changes recorded by setup; it does not revert Git code inside an already-linked checkout. To change the code, use Git and rerun setup from the checkout that owns the links. A separate explicit uninstall of tools or packages is a different operation and is not provided by `--rollback`.

After rollback, open a fresh interactive shell or run `hash -r`, then check which binaries and configuration are selected:

```sh
command -v starship rg lsd bat gitui zellij cargo rustc
mise config ls
git -C ~/dotfiles status
```

The Mise fragment link is gone when setup created it and `mise config ls` should no longer list `00-dotfiles.toml`; preexisting same-checkout links or restored configuration remain. Mise itself and its downloaded tool directories are intentionally left installed by rollback; if your restored shell configuration or custom `PATH` still picks up Mise shims, either keep that behavior intentionally or remove/reorder it yourself after verifying the resolution above. Existing Cargo copies and rustup proxies remain available wherever your restored shell configuration puts `~/.cargo/bin` on `PATH`. Run `bash ./new.bash --gui` (or `setup-config.sh --gui` and `dotfiles-cli-install`) to adopt the migrated configuration again.

## Daily commands

Run these from any directory, including a repository with its own `mise.toml`, lockfile, and toolchain pin:

| Command | Behavior |
| --- | --- |
| `update_tools` | Fast CLI-only update. Runs `mise upgrade --global` against only the tools whose active source is the dotfiles fragment, using an isolated temporary directory; unrelated global tools, project configs, and lockfiles are untouched. |
| `update_tools --dry-run` | Shows what `update_tools` would change without installing anything. |
| `update_rust_tools` | Compatibility alias/wrapper for `update_tools`. |
| `update_rust` | Updates only the `stable` rustup channel with `~/.cargo` and `~/.rustup` roots, `HOME` isolation, and `RUSTUP_TOOLCHAIN` unset. Beta, nightly, and pinned toolchains are left intact. |
| `rustup-report` | Manual disk-usage report; no longer run automatically by setup or `sau`. |
| `sau` | Runs the OS update, stable Rust update, then CLI update in that order. It stops and returns the failing status on the first failure. |
| `dotfiles-cli-update [--dry-run]` / `dotfiles-rustup-update` | The underlying scripts used by the shell functions; they work without an interactive shell hook. |
| `dotfiles-rust-update [all\|tools]` | Thin compatibility wrapper: `all` runs stable Rust then CLI updates, `tools` runs only the CLI update. |

Setup records the selected profile in `$XDG_STATE_HOME/dotfiles/profile` (`full` or `minimal`, mode `0600`), and the shell wrappers fall back to the legacy `managed-links.tsv` manifest when that marker is absent. On a minimal machine the developer helper scripts are not linked, so `update_rust` and `update_tools` (and their compatibility wrappers) skip cleanly and `sau` only does the configured OS update. On a full profile the wrappers call the owned `~/.local/bin/...` helper only after validating that it is an executable, dotfiles-owned symlink; a missing, broken, non-executable, or foreign helper is reported with a nonzero status instead of silently skipping. Missing Mise, missing or incompatible Mise configuration, and missing rustup are likewise reported with nonzero statuses from the underlying scripts. `sau` preserves command order (OS update, stable Rust update, then CLI update), stops on the first failure, and never reports success unconditionally. No background schedule exists; updates happen only when you invoke these commands or setup.

The CLI updater derives the dotfiles-managed tool set from the source path recorded in Mise's global state, so there is no second hard-coded list. To add another tool, edit `.config/mise/conf.d/00-dotfiles.toml` and rerun setup:

```toml
[tools]
"aqua:owner/repository" = "latest"
```

Prefer an `aqua:` recipe first because it carries upstream verification metadata. Use `mise registry NAME`, `mise ls-remote aqua:owner/repository`, and `mise tool aqua:owner/repository` to inspect recipes. If an Aqua recipe genuinely lacks a working native asset, use the explicit `github:` backend with verified asset selection instead:

```toml
"github:owner/repository" = { version = "latest", matching = "tool", rename_exe = "tool" }
```

or a per-platform `asset_pattern`/`checksum` table as described by the [GitHub backend](https://mise.jdx.dev/dev-tools/backends/github.html). Document any such exception in the change; never disable verification or fall back to Cargo/source compilation or QuickInstall.

To pin a tool, replace `latest` with an exact release and rerun setup or `dotfiles-cli-install`:

```toml
"aqua:gitui-org/gitui" = "0.28.1"
```

Exact pins are left alone by `update_tools` and are not subject to the release-age filter; `update_tools` never downgrades a pinned tool. If a release asset is temporarily missing, setup exits nonzero without deleting a working installation, names the missing tool, and tells you to pin a known working release and rerun setup. Repairing a locally missing executable uses staged replacement and restores the previous directory on any failure; healthy tools are not touched and missing shims are repaired with `mise reshim` without reinstalling tools.

### Optional OpenCode setup failures

Core Mise-managed CLI provisioning runs independently before the optional OpenCode CLI installation and browser setup. If installing OpenCode or configuring its MCP entry fails, setup continues the remaining independent steps (for example fzf integration, shell selection checks, Nerd Font setup, and local setup hooks), then exits nonzero with an actionable summary listing each failed optional step and a retry command. A required Mise CLI provisioning failure still stops setup with its nonzero status before OpenCode setup begins.

## Running the live harnesses

The deterministic test suite and CI-equivalent lint checks are:

```sh
python3 -m unittest discover -s tests -v
shellcheck -x new.bash setup-config.sh bin/dotfiles-cli-install bin/dotfiles-cli-update bin/dotfiles-mise-lib.sh bin/dotfiles-rustup-update bin/dotfiles-rust-update bin/dotfiles-ai-build bin/rustup-report tests/live-common.sh tests/run-macos-arm64-live.sh tests/run-ubuntu-arm64-lima.sh tests/ubuntu-arm64-live.sh
ruff check tests
git diff --check
```

The native macOS ARM64 harness runs real `setup-config.sh`, real Mise download/install, the six native ARM64 tools, shell startup and Starship initialization, installed and missing project pins, two consecutive real `update_tools` runs, an isolated one-tool upgrade fixture, missing-shim and staged broken-binary repair, and rollback twice in isolated temporary HOME/XDG directories with a copied checkout. The update evidence records elapsed times, executable paths, versions, unchanged hashes and mtimes, and download logs. It never modifies your real home, Homebrew installation, login shell, fonts, or system packages. Requirements are Apple Silicon macOS, `zsh`, `jq`, `python3`, network access, and a compatible Mise binary (auto-detected or set `MISE_BIN`):

```sh
EVIDENCE_DIR=/tmp/dotfiles-macos-evidence tests/run-macos-arm64-live.sh
```

It writes logs and snapshots to `EVIDENCE_DIR` outside the checkout (defaults to a temporary directory) and removes only its own temporary root unless `KEEP_TMP=1`. The macOS harness uses an isolated rustup proxy fixture to verify shell proxy resolution and `PATH` ordering without mutating your Cargo installation; real rustup proxies are exercised by the Ubuntu harness. Exclusions are recorded in the evidence directory: it does not run Homebrew/apt bootstrap, login-shell changes, font installation, or system package upgrades.

The reproducible live Ubuntu 26.04 LTS ARM64 entry point uses a temporary native Apple Virtualization VM through Lima and never mounts the host home, Docker socket, or credentials:

```sh
LIMACTL=/path/to/limactl EVIDENCE_DIR=/tmp/dotfiles-evidence tests/run-ubuntu-arm64-lima.sh
```

It copies the working tree (including new files, excluding Git metadata, caches, and secrets) into the guest, verifies Ubuntu 26.04 ARM64, installs guest prerequisites, creates ordinary non-root `dotmin` and `dotfull` users with guest-only passwordless sudo, and exercises the real bootstrap, Mise provisioning, six native CLIs, link creation, shell startup, installed and missing project pins, parent-working-directory shell tests, actual Starship initialization, `la`, `PATH` ordering, rustup proxies, project isolation, updates, isolated upgrade fixture, missing-shim and broken-tool repair, and reruns twice for each profile. The guest script requires `DOTFILES_LIVE_DISPOSABLE=1` (the Lima runner passes it), refuses to reuse or delete existing test users, and deletes only the disposable VM/profile and its temp root unless `KEEP_VM=1`; provided evidence is copied outside the checkout. Shared shell assertions live in `tests/live-common.sh`. Clearly labeled exclusions: no real system-wide `sau` upgrade is run in the guest (deterministic tests stub OS updates and assert ordering), and the unrelated OpenCode CLI is fixture-isolated in the full bootstrap because its current npm CLI returns HTTP 500 for `mcp list`/`debug config` in this environment. Mise, downloads, the six binaries, architecture, and the CLI updater are never mocked in live tests.

## Other managed configuration

The full setup installs `rustup-report`, which shows the disk usage of every installed Rust toolchain and lists additional toolchains for manual review, excluding the stable channel and toolchains marked active or default. The report cannot infer project pins and never removes toolchains. Run it manually when needed.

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

Managed files are linked individually to this checkout, so unrelated files in configuration directories remain in place. Keep the checkout at its installed location, or rerun setup after moving it. Zsh paths follow `ZDOTDIR`, and XDG configuration links follow `XDG_CONFIG_HOME`; absolute `MISE_CONFIG_DIR` is respected for the Mise fragment, and relative XDG paths fall back to the safe defaults.

A conflicting file or file symlink is moved into a private, timestamped backup under `~/.local/state/dotfiles` or `$XDG_STATE_HOME/dotfiles`; directory targets are refused, and full setup refuses to replace an unrelated existing Mise fragment. `manifest.tsv` records the original path, backup path, and original permission mode. Paths under `originals/` mirror their original locations. `setup-config.sh --rollback` safely validates and restores these entries and removes only verified owned links; to restore a single entry manually, remove its installed symlink, move the backup to its original path, and apply its recorded mode with `chmod` when present. Existing private overrides are copied into `private/`. Failed setup rolls back its changes; if restoration also fails, the backup is retained and its path is printed. Links to repository files that setup no longer provides are pruned on the next run. The current set is tracked in `~/.local/state/dotfiles/managed-links.tsv` or `$XDG_STATE_HOME/dotfiles/managed-links.tsv`, and the selected profile in the adjacent `profile` marker.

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
