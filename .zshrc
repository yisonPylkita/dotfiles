# Shared interactive settings. setup-config.sh links this file into your home.
# Credentials and machine-specific overrides belong in ~/.zsh_local (ignored).

# Skip all this for non-interactive shells
[[ -o interactive ]] || return
_dotfiles_loaded_source="${(%):-%x}"
if [[ "$_dotfiles_loaded_source" != /* ]]; then
	_dotfiles_loaded_source="$(pwd -P)/$_dotfiles_loaded_source"
fi
typeset -U path PATH

# Node version manager; the system Node remains the default.
if command -v fnm >/dev/null 2>&1; then
	eval "$(fnm env --use-on-cd --shell zsh)"
fi

# fzf - commands history fuzzy finder. Also interactive files searcher
# Prefer the cloned fzf (with shell integration) over an older system package.
if [[ -d "$HOME/.fzf/bin" ]]; then
	path=("$HOME/.fzf/bin" $path)
fi
[ -f ~/.fzf.zsh ] && source ~/.fzf.zsh

# Rust
if [[ -r "$HOME/.cargo/env" ]]; then
	source "$HOME/.cargo/env"
fi

# MacOS stuff
if [[ -d "/Applications/Visual Studio Code.app/Contents/Resources/app/bin" ]]; then
	export PATH="$PATH:/Applications/Visual Studio Code.app/Contents/Resources/app/bin"
fi

# Homebrew on Linux
[[ -f "/home/linuxbrew/.linuxbrew/bin/brew" ]] && eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"

export GOPATH="$HOME/go"
export PATH="$PATH:$GOPATH/bin"

path=("$HOME/.cargo/bin" "$HOME/.local/bin" $path)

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
mise_shims_dir="$mise_data_dir/shims"
if command -v mise >/dev/null 2>&1; then
	eval "$(mise activate zsh)"
fi

# Prompt
starship_path="$(command -v starship 2>/dev/null || true)"
if [[ -n "$starship_path" && "$starship_path" != "$mise_shims_dir/starship" ]]; then
	eval "$(starship init zsh)"
fi
unset mise_data_dir mise_data_xdg mise_shims_dir starship_path

# ZSH history settings - Never expire history
HISTFILE="$HOME/.zsh_history"
HISTSIZE=999999999            # Practically unlimited history in memory
SAVEHIST=$HISTSIZE            # Match SAVEHIST to HISTSIZE
setopt BANG_HIST              # Treat the '!' character specially during expansion
setopt EXTENDED_HISTORY       # Write the ":start:elapsed;command" format
setopt INC_APPEND_HISTORY     # Write to history file immediately, not when shell exits
setopt SHARE_HISTORY          # Share history between all sessions
setopt HIST_EXPIRE_DUPS_FIRST # Expire duplicate entries first when trimming history
setopt HIST_IGNORE_DUPS       # Don't record an entry that was just recorded again
setopt HIST_IGNORE_ALL_DUPS   # Delete old recorded entry if it is a new duplicate
setopt HIST_FIND_NO_DUPS      # Do not display a line previously found
setopt HIST_IGNORE_SPACE      # Don't record an entry starting with a space
setopt HIST_SAVE_NO_DUPS      # Don't write duplicate entries in the history file
setopt HIST_REDUCE_BLANKS     # Remove superfluous blanks before recording entry
setopt HIST_VERIFY            # Don't execute immediately upon history expansion

# fpath
fpath+=~/.zfunc

# Homebrew autocompletion
if type brew &>/dev/null; then
	FPATH="$(brew --prefix)/share/zsh/site-functions:${FPATH}"
fi

# Autocompletion
autoload -Uz compinit
compinit

# Aliases
get_preferred_editor() {
	command -v nvim >/dev/null 2>&1 && echo 'nvim' && return
	command -v vim >/dev/null 2>&1 && echo 'vim' && return
	echo 'vi'
}

if [[ -z "${EDITOR:-}" ]]; then
	export EDITOR="$(get_preferred_editor)"
fi

_dotfiles_manifest_has_helper() {
	local manifest="$1"
	local name="$2"
	local bin_phys
	grep -Fqx -- "$HOME/.local/bin/$name" "$manifest" 2>/dev/null && return 0
	bin_phys="$(cd -P "$HOME/.local/bin" 2>/dev/null && pwd -P)" || return 1
	[[ -n "$bin_phys" ]] || return 1
	grep -Fqx -- "$bin_phys/$name" "$manifest" 2>/dev/null
}

_dotfiles_profile_mode() {
	local state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
	local state_dir marker manifest marker_value
	if [[ "$state_home" != /* ]]; then
		state_home="$HOME/.local/state"
	fi
	state_dir="$state_home/dotfiles"
	marker="$state_dir/profile"
	if [[ -r "$marker" ]]; then
		marker_value=''
		IFS= read -r marker_value < "$marker" || true
		case "$marker_value" in
			full|minimal)
				printf '%s\n' "$marker_value"
				return 0
				;;
		esac
	fi
	manifest="$state_dir/managed-links.tsv"
	if [[ -r "$manifest" ]]; then
		if _dotfiles_manifest_has_helper "$manifest" dotfiles-cli-update || \
			_dotfiles_manifest_has_helper "$manifest" dotfiles-rustup-update; then
			printf 'full\n'
			return 0
		fi
		printf 'minimal\n'
		return 0
	fi
	printf 'minimal\n'
}

_dotfiles_resolve_path() {
	local target="$1"
	local link directory
	local hops=0
	[[ -n "$target" ]] || return 1
	[[ "$target" == /* ]] || target="$PWD/$target"
	while [[ -L "$target" ]]; do
		hops=$((hops + 1))
		((hops <= 40)) || return 1
		link="$(readlink "$target" 2>/dev/null)" || return 1
		case "$link" in
			/*) target="$link" ;;
			*) target="${target:h}/$link" ;;
		esac
	done
	if [[ -d "$target" ]]; then
		(cd -P -- "$target" 2>/dev/null && pwd -P)
		return
	fi
	[[ -e "$target" ]] || return 1
	directory="$(cd -P -- "${target:h}" 2>/dev/null && pwd -P)" || return 1
	if [[ "$directory" == "/" ]]; then
		printf '/%s\n' "${target:t}"
	else
		printf '%s/%s\n' "$directory" "${target:t}"
	fi
}

_dotfiles_expected_checkout() {
	local loaded_file resolved
	loaded_file="${_dotfiles_loaded_source:-${(%):-%x}}"
	resolved="$(_dotfiles_resolve_path "$loaded_file")" || return 1
	[[ -n "$resolved" ]] || return 1
	printf '%s\n' "${resolved:h}"
}

_dotfiles_owned_helper() {
	local helper_path="$1"
	local name="$2"
	local state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
	local manifest expected_checkout expected_source resolved_helper resolved_expected
	if [[ "$state_home" != /* ]]; then
		state_home="$HOME/.local/state"
	fi
	manifest="$state_home/dotfiles/managed-links.tsv"
	[[ -L "$helper_path" && -f "$helper_path" && -x "$helper_path" ]] || return 1
	expected_checkout="$(_dotfiles_expected_checkout)" || return 1
	expected_source="$expected_checkout/bin/$name"
	[[ -f "$expected_source" && -x "$expected_source" ]] || return 1
	resolved_helper="$(_dotfiles_resolve_path "$helper_path")" || return 1
	resolved_expected="$(_dotfiles_resolve_path "$expected_source")" || return 1
	[[ "$resolved_helper" == "$resolved_expected" ]] || return 1
	if [[ -r "$manifest" ]]; then
		_dotfiles_manifest_has_helper "$manifest" "$name" || return 1
	fi
	return 0
}

update_rust() {
	local mode helper
	mode="$(_dotfiles_profile_mode)"
	if [[ "$mode" != full ]]; then
		return 0
	fi
	helper="$HOME/.local/bin/dotfiles-rustup-update"
	if ! _dotfiles_owned_helper "$helper" dotfiles-rustup-update; then
		printf 'Error: full dotfiles profile helper is missing, broken, or not executable, or not owned by the expected checkout: %s. Rerun setup --gui to repair it.\n' "$helper" >&2
		return 1
	fi
	"$helper"
}

update_tools() {
	local mode helper
	mode="$(_dotfiles_profile_mode)"
	if [[ "$mode" != full ]]; then
		return 0
	fi
	helper="$HOME/.local/bin/dotfiles-cli-update"
	if ! _dotfiles_owned_helper "$helper" dotfiles-cli-update; then
		printf 'Error: full dotfiles profile helper is missing, broken, or not executable, or not owned by the expected checkout: %s. Rerun setup --gui to repair it.\n' "$helper" >&2
		return 1
	fi
	"$helper" "$@"
}

update_rust_tools() {
	update_tools "$@"
}

update_system() {
	if [[ $(uname) == "Darwin" ]]; then
		brew update && brew upgrade
	elif command -v apt >/dev/null 2>&1; then
		sudo apt update && sudo apt upgrade --yes
	else
		echo "Unsupported OS; cannot update automatically" >&2
		return 1
	fi
}

alias git='LANG=en_US.UTF-8 git'

alias vi="$EDITOR"
alias _='sudo '
if command -v lsd >/dev/null 2>&1; then
	alias la='lsd -la'
else
	alias la='ls -la'
fi
alias gss='git status'
alias gpl='git pull'
alias gco='git checkout'
alias gcmsg='git commit -S -m'
alias grbi='git rebase -i'
alias gcl='git clean -fdx'
sau() {
	local rc
	update_system
	rc=$?
	if (( rc != 0 )); then
		return $rc
	fi
	update_rust
	rc=$?
	if (( rc != 0 )); then
		return $rc
	fi
	update_tools
}
alias sai='sudo apt install'
alias htop='htop -d10'
# Docker aliases
alias dps='docker ps'
alias dpsa='docker ps --all'
alias dc='docker-compose'

alias gcm="git checkout main"

alias cr='git rev-parse --is-inside-work-tree >/dev/null 2>&1 && cd "$(git rev-parse --show-toplevel)"'

# direnv
if command -v direnv >/dev/null 2>&1; then
	eval "$(direnv hook zsh)"
fi

export LANG="en_US.UTF-8"
export LC_ALL="en_US.UTF-8"

# code resolves to VS Code via PATH (/Applications/Visual Studio Code.app/.../bin/code)
if [[ $OSTYPE == darwin* ]]; then
	export BROWSER="open"
else
	export BROWSER="xdg-open"
fi

loop() {
  local count=0
  while eval "$@"; do
    ((count++))
    echo "\n✓ Pass $count succeeded, running again..."
  done
  echo "\n✗ Failed after $count successful pass(es)."
  return 1
}

# Local / machine-specific overrides (not tracked)
if [[ -r "$HOME/.zsh_local" ]]; then
	source "$HOME/.zsh_local"
fi
