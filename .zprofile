# macOS /etc/zprofile runs path_helper after .zshenv; restore local tool priority.
typeset -U path PATH
brew_prefix=""
for brew_bin in /opt/homebrew/bin /usr/local/bin /home/linuxbrew/.linuxbrew/bin; do
  if [[ -x "$brew_bin/brew" ]]; then
    brew_prefix="$brew_bin"
    eval "$("$brew_bin/brew" shellenv)"
    break
  fi
done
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
mise_shims=''
if [[ -d "$mise_data_dir/shims" ]]; then
  if command -v mise >/dev/null 2>&1 || [[ -x "$HOME/.local/bin/mise" || -x "$HOME/.cargo/bin/mise" || -x /opt/homebrew/bin/mise || -x /usr/local/bin/mise || -x /home/linuxbrew/.linuxbrew/bin/mise || -x /usr/bin/mise ]]; then
    mise_shims="$mise_data_dir/shims"
  fi
fi
local_paths=()
if [[ -n "$mise_shims" ]]; then
  local_paths+=("$mise_shims")
fi
local_paths+=("$HOME/.cargo/bin" "$HOME/.local/bin")
[[ -d "$HOME/.local/share/fnm" ]] && local_paths+=("$HOME/.local/share/fnm")
if [[ -n "$brew_prefix" ]]; then
  path=("${local_paths[@]}" "$brew_prefix" $path)
else
  path=("${local_paths[@]}" $path)
fi
unset brew_bin brew_prefix local_paths mise_data_dir mise_data_xdg mise_shims
export PATH
[[ -r "$HOME/.zshenv_local" ]] && source "$HOME/.zshenv_local"
