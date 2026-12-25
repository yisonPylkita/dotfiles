# Shared setup for every Zsh session, including noninteractive commands.
typeset -U path PATH

# rustup lives outside the system package manager.
if [[ -r "$HOME/.cargo/env" ]]; then
  source "$HOME/.cargo/env"
fi

# Discover the standard Homebrew prefixes without starting brew on every shell.
for brew_bin in /opt/homebrew/bin /usr/local/bin /home/linuxbrew/.linuxbrew/bin; do
  if [[ -x "$brew_bin/brew" ]]; then
    path=("$brew_bin" $path)
    break
  fi
done
unset brew_bin

# Prefer cargo-installed Rust tools over Homebrew duplicates.
path=("$HOME/.cargo/bin" $path)

# Keep user-local tools ahead of system tools.
[[ -d "$HOME/.local/share/fnm" ]] && path=("$HOME/.local/share/fnm" $path)
path=("$HOME/.local/bin" $path)

mise_data_dir="${MISE_DATA_DIR:-}"
if [[ -n "$mise_data_dir" && "$mise_data_dir" != /* ]]; then
  mise_data_dir=''
fi
if [[ -z "$mise_data_dir" ]]; then
  mise_data_xdg="${XDG_DATA_HOME:-$HOME/.local/share}"
  if [[ "$mise_data_xdg" != /* ]]; then
    mise_data_xdg="$HOME/.local/share"
  fi
  while [[ "$mise_data_xdg" == */ && "$mise_data_xdg" != "/" ]]; do
    mise_data_xdg="${mise_data_xdg%/}"
  done
  mise_data_dir="$mise_data_xdg/mise"
fi
if [[ -d "$mise_data_dir/shims" ]] && command -v mise >/dev/null 2>&1; then
  path=("$mise_data_dir/shims" $path)
fi
unset mise_data_dir mise_data_xdg
export PATH

[[ -r "$HOME/.zshenv_local" ]] && source "$HOME/.zshenv_local"
