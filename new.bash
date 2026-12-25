#!/usr/bin/env bash

# Script for setting up a new Unix environment.
# Supported: Ubuntu 26.04 LTS and macOS.
#
# By default this installs a minimal terminal environment for a server or a
# fresh machine. Pass --gui to install the full interactive development
# environment: editors, language runtimes, AI and browser tooling, the GUI
# terminal, and the Nerd Font.
#
# Developer runtimes come from the operating system:
#   macOS: Homebrew
#   Ubuntu: apt
# Node uses the system LTS unless it is too old for the current tools; in
# that case fnm installs a newer LTS. Rust is managed by rustup, and the
# interactive CLI tools are prebuilt Mise-managed binaries.
#
# Usage:
#   bash new.bash
#   bash new.bash --gui
#   bash <(curl -fsSL https://yisonpylkita.github.io/new.bash)
#   bash <(curl -fsSL https://yisonpylkita.github.io/new.bash) --gui

GUI_SETUP=false
while (( $# > 0 )); do
	case "$1" in
		--gui)
			GUI_SETUP=true
			shift
			;;
		--help|-h)
			printf 'Usage: bash ./new.bash [--gui]\n'
			printf '  --gui          Include the full interactive development environment.\n'
			exit 0
			;;
		*)
			printf 'Unknown option: %s\n' "$1" >&2
			exit 64
			;;
	esac
done

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
LOCAL_DOTFILES_DIR=''
if [[ -f "$SCRIPT_DIR/setup-config.sh" ]]; then
	LOCAL_DOTFILES_DIR="$SCRIPT_DIR"
fi

set +x
set -e

export CARGO_HOME="$HOME/.cargo"
export RUSTUP_HOME="$HOME/.rustup"
export CARGO_INSTALL_ROOT="$HOME/.cargo"
unset RUSTUP_TOOLCHAIN
export PATH="$HOME/.cargo/bin:$HOME/.local/bin:$PATH"
cd "$HOME"

export DEBIAN_FRONTEND=noninteractive

RESTORE=$(echo -en '\033[0m')
BLUE=$(echo -en '\033[01;34m')
optional_failed=false

AI_CHROME_URL="https://github.com/yisonPylkita/ai-chrome.git"

ai_chrome_fail() {
	local dest="$1"
	local reason="$2"
	local inspect_command="$3"
	printf 'Error: %s %s.\nSetup stopped.\nInspect with: %s\n' "$dest" "$reason" "$inspect_command" >&2
	return 1
}

is_expected_ai_chrome_remote() {
	local url="$1"
	while [[ "$url" == */ ]]; do
		url="${url%/}"
	done
	url="${url%.git}"
	case "$url" in
		"https://github.com/yisonPylkita/ai-chrome"|"git@github.com:yisonPylkita/ai-chrome"|"ssh://git@github.com/yisonPylkita/ai-chrome")
			return 0
			;;
	esac
	return 1
}

sync_ai_chrome() {
	local dest="$HOME/ai-chrome"
	local branch="main"
	local top_level remote_url git_dir branch_name current_head remote_tip
	if ! command -v git >/dev/null 2>&1; then
		printf 'Error: git is required to synchronize %s.\n' "$dest" >&2
		return 1
	fi
	if [[ ! -e "$dest" && ! -L "$dest" ]]; then
		if ! git clone --branch "$branch" "$AI_CHROME_URL" "$dest"; then
			ai_chrome_fail "$dest" "could not be cloned from $AI_CHROME_URL" "git clone $AI_CHROME_URL \"$dest\""
			return 1
		fi
	elif [[ ! -d "$dest" || -L "$dest" ]]; then
		ai_chrome_fail "$dest" "is not a Git repository checkout" "ls -la \"$dest\""
		return 1
	fi
	if ! top_level="$(git -C "$dest" rev-parse --show-toplevel 2>/dev/null)"; then
		ai_chrome_fail "$dest" "is not a Git repository root" "git -C \"$dest\" status"
		return 1
	fi
	if [[ "$(cd -P "$dest" && pwd -P)" != "$(cd -P "$top_level" && pwd -P)" ]]; then
		ai_chrome_fail "$dest" "is not the expected Git repository root" "git -C \"$dest\" rev-parse --show-toplevel"
		return 1
	fi
	if ! remote_url="$(git -C "$dest" config --get remote.origin.url 2>/dev/null)"; then
		ai_chrome_fail "$dest" "has no origin remote" "git -C \"$dest\" remote -v"
		return 1
	fi
	if ! is_expected_ai_chrome_remote "$remote_url"; then
		ai_chrome_fail "$dest" "has unexpected origin remote: $remote_url" "git -C \"$dest\" remote -v"
		return 1
	fi
	if ! git_dir="$(git -C "$dest" rev-parse --absolute-git-dir 2>/dev/null)"; then
		ai_chrome_fail "$dest" "is not a Git repository root" "git -C \"$dest\" status"
		return 1
	fi
	if [[ -e "$git_dir/index.lock" || -e "$git_dir/MERGE_HEAD" || -e "$git_dir/CHERRY_PICK_HEAD" || -e "$git_dir/REVERT_HEAD" || -e "$git_dir/BISECT_LOG" || -d "$git_dir/rebase-merge" || -d "$git_dir/rebase-apply" ]]; then
		ai_chrome_fail "$dest" "has a Git operation in progress" "git -C \"$dest\" status"
		return 1
	fi
	if ! branch_name="$(git -C "$dest" symbolic-ref --quiet --short HEAD 2>/dev/null)"; then
		ai_chrome_fail "$dest" "is on a detached HEAD, expected branch $branch" "git -C \"$dest\" status"
		return 1
	fi
	if [[ "$branch_name" != "$branch" ]]; then
		ai_chrome_fail "$dest" "is on branch $branch_name, expected $branch" "git -C \"$dest\" branch --show-current"
		return 1
	fi
	if [[ -n "$(git -C "$dest" status --porcelain)" ]]; then
		printf 'Error: %s contains local changes.\nSetup stopped to preserve your work.\nInspect with: git -C "%s" status\n' "$dest" "$dest" >&2
		return 1
	fi
	if ! git -C "$dest" fetch origin "$branch"; then
		ai_chrome_fail "$dest" "could not fetch origin $branch" "git -C \"$dest\" fetch origin $branch"
		return 1
	fi
	current_head="$(git -C "$dest" rev-parse HEAD)"
	remote_tip="$(git -C "$dest" rev-parse FETCH_HEAD)"
	if [[ "$current_head" != "$remote_tip" ]]; then
		if ! git -C "$dest" merge-base --is-ancestor HEAD "$remote_tip"; then
			if git -C "$dest" merge-base --is-ancestor "$remote_tip" HEAD; then
				ai_chrome_fail "$dest" "has local commits not on origin/$branch" "git -C \"$dest\" log origin/$branch..HEAD"
			else
				ai_chrome_fail "$dest" "has history diverged from origin/$branch" "git -C \"$dest\" status"
			fi
			return 1
		fi
		if ! git -C "$dest" merge --ff-only FETCH_HEAD; then
			ai_chrome_fail "$dest" "could not fast-forward to origin/$branch" "git -C \"$dest\" status"
			return 1
		fi
	fi
	if [[ ! -f "$dest/setup.sh" ]]; then
		ai_chrome_fail "$dest" "is missing setup.sh after synchronization" "ls -la \"$dest\""
		return 1
	fi
	return 0
}

get_system_type() {
	if [[ $(uname) == "Darwin" ]]; then
		echo "MacOS"
	elif command -v apt-get &>/dev/null; then
		ID=''
		VERSION_ID=''
		if command -v lsb_release &>/dev/null; then
			ID="$(lsb_release -si | tr '[:upper:]' '[:lower:]')"
			VERSION_ID="$(lsb_release -sr)"
		elif [[ -r /etc/os-release ]]; then
			# shellcheck source=/dev/null
			source /etc/os-release
		fi
		case "$ID:$VERSION_ID" in
			ubuntu:26.04)
				echo "U${VERSION_ID}"
				;;
			*)
				printf 'Unsupported distribution: %s %s\n' "$ID" "$VERSION_ID" >&2
				return 1
				;;
		esac
	else
		printf 'Unsupported system\n' >&2
		return 1
	fi
}

SYSTEM_TYPE="$(get_system_type)"
echo "${BLUE}System type: $SYSTEM_TYPE${RESTORE}"

BREW_BIN=''

find_homebrew() {
	if command -v brew &>/dev/null; then
		BREW_BIN="$(command -v brew)"
		return 0
	fi
	for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew /home/linuxbrew/.linuxbrew/bin/brew; do
		if [[ -x "$brew_bin" ]]; then
			BREW_BIN="$brew_bin"
			return 0
		fi
	done
	return 1
}

ensure_homebrew() {
	if find_homebrew; then
		eval "$("$BREW_BIN" shellenv)"
		return
	fi
	/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
	for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew /home/linuxbrew/.linuxbrew/bin/brew; do
		if [[ -x "$brew_bin" ]]; then
			BREW_BIN="$brew_bin"
			break
		fi
	done
	if ! find_homebrew; then
		printf 'Error: Homebrew installation did not provide a brew command.\n' >&2
		return 1
	fi
	eval "$("$BREW_BIN" shellenv)"
}

brew_formula_installed() {
	"$BREW_BIN" list --formula "$1" >/dev/null 2>&1
}

brew_cask_installed() {
	"$BREW_BIN" list --cask "$1" >/dev/null 2>&1
}

ensure_brew_formulas() {
	local package
	local -a missing=()
	for package in "$@"; do
		if ! brew_formula_installed "$package"; then
			missing+=("$package")
		fi
	done
	if (( ${#missing[@]} > 0 )); then
		"$BREW_BIN" install "${missing[@]}"
	fi
}

ensure_brew_cask() {
	if ! brew_cask_installed "$1"; then
		"$BREW_BIN" install --cask "$1"
	fi
}

apt_package_installed() {
	dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null | grep -q '^.i'
}

APT_INDEXES_REFRESHED=false

refresh_apt_indexes_if_needed() {
	if [[ "$APT_INDEXES_REFRESHED" == false ]]; then
		sudo apt-get update
		APT_INDEXES_REFRESHED=true
	fi
}

ensure_apt_packages() {
	local package
	local -a missing=()
	for package in "$@"; do
		if ! apt_package_installed "$package"; then
			missing+=("$package")
		fi
	done
	if (( ${#missing[@]} > 0 )); then
		refresh_apt_indexes_if_needed
		sudo apt-get install -y "${missing[@]}"
	fi
}

MISE_BIN=''

find_existing_mise() {
	local candidate
	candidate="$(command -v mise 2>/dev/null || true)"
	if [[ -n "$candidate" && -x "$candidate" ]]; then
		MISE_BIN="$candidate"
		return 0
	fi
	return 1
}

ensure_mise_apt_repo() {
	local changed=false
	local tmp
	if [[ ! -f /etc/apt/keyrings/mise-archive-keyring.asc ]]; then
		tmp="$(mktemp)"
		curl -fsSL https://mise.jdx.dev/gpg-key.pub -o "$tmp"
		sudo mkdir -p /etc/apt/keyrings
		sudo install -m 0644 "$tmp" /etc/apt/keyrings/mise-archive-keyring.asc
		rm -f "$tmp"
		changed=true
	fi
	if [[ ! -f /etc/apt/sources.list.d/mise.list ]]; then
		tmp="$(mktemp)"
		printf '%s\n' 'deb [signed-by=/etc/apt/keyrings/mise-archive-keyring.asc] https://mise.jdx.dev/deb stable main' > "$tmp"
		sudo mkdir -p /etc/apt/sources.list.d
		sudo install -m 0644 "$tmp" /etc/apt/sources.list.d/mise.list
		rm -f "$tmp"
		changed=true
	fi
	if [[ "$changed" == true ]]; then
		sudo apt-get update
		APT_INDEXES_REFRESHED=true
	fi
}

ensure_mise_linux() {
	if find_existing_mise; then
		printf 'Using Mise at %s\n' "$MISE_BIN"
		return 0
	fi
	ensure_mise_apt_repo
	if ! apt_package_installed mise; then
		refresh_apt_indexes_if_needed
		sudo apt-get install -y mise
	fi
	if ! find_existing_mise; then
		printf 'Error: Mise is installed but mise was not found on PATH.\n' >&2
		return 1
	fi
	printf 'Installed Mise at %s\n' "$MISE_BIN"
}

ensure_mise_macos() {
	if find_existing_mise; then
		printf 'Using Mise at %s\n' "$MISE_BIN"
		return 0
	fi
	if brew_formula_installed mise; then
		"$BREW_BIN" upgrade --force-bottle mise
	else
		"$BREW_BIN" install --force-bottle mise
	fi
	if ! find_existing_mise; then
		printf 'Error: Homebrew installed Mise but mise was not found on PATH.\n' >&2
		return 1
	fi
	printf 'Installed Mise at %s\n' "$MISE_BIN"
}

ensure_mise() {
	if [[ -n "${DOTFILES_MISE_BIN:-}" ]]; then
		if [[ ! -x "$DOTFILES_MISE_BIN" ]]; then
			printf 'Error: DOTFILES_MISE_BIN is not executable: %s\n' "$DOTFILES_MISE_BIN" >&2
			return 1
		fi
		MISE_BIN="$DOTFILES_MISE_BIN"
		printf 'Using Mise at %s\n' "$MISE_BIN"
	elif [[ $SYSTEM_TYPE == "MacOS" ]]; then
		ensure_mise_macos
	else
		ensure_mise_linux
	fi
	export DOTFILES_MISE_BIN="$MISE_BIN"
}

if [[ $SYSTEM_TYPE == U* ]]; then
	echo "${BLUE}Ensuring basic system packages (apt)${RESTORE}"
	ensure_apt_packages \
		zsh tmux jq htop curl git ca-certificates unzip

	if [[ "$GUI_SETUP" == true ]]; then
		sync_ai_chrome || exit 1
		echo "${BLUE}Ensuring development packages (apt)${RESTORE}"
		ensure_apt_packages \
			cmake neovim build-essential pkg-config openssl libssl-dev \
			fzf git-lfs fontconfig python3 python3-venv python3-pip \
			pipx direnv nodejs npm
		echo "${BLUE}Ensuring GUI terminal (Ghostty via apt)${RESTORE}"
		if ! ensure_apt_packages ghostty; then
			echo "${BLUE}Ghostty is unavailable in apt; skipping.${RESTORE}"
		fi
		echo "${BLUE}Ensuring Mise${RESTORE}"
		ensure_mise
	fi
elif [[ $SYSTEM_TYPE == "MacOS" ]]; then
	if [[ "$GUI_SETUP" == true ]]; then
		sync_ai_chrome || exit 1
	fi
	ensure_homebrew
	echo "${BLUE}Ensuring basic CLI tools (brew)${RESTORE}"
	ensure_brew_formulas zsh tmux jq htop
	if [[ "$GUI_SETUP" == true ]]; then
		echo "${BLUE}Ensuring development CLI tools (brew)${RESTORE}"
		ensure_brew_formulas \
			neovim fzf git-lfs python node fnm direnv uv
		echo "${BLUE}Ensuring GUI apps (brew --cask)${RESTORE}"
		ensure_brew_cask ghostty
		echo "${BLUE}Ensuring Mise${RESTORE}"
		ensure_mise
	fi
fi

if ! git config --global --get init.defaultBranch >/dev/null 2>&1; then
	git config --global init.defaultBranch main
fi
if command -v git-lfs >/dev/null 2>&1; then
	git lfs install
fi

if [[ "$GUI_SETUP" == true ]]; then
	echo "${BLUE}Configuring Node.js and fnm${RESTORE}"
	export PATH="$HOME/.local/bin:$PATH"
	if [[ $SYSTEM_TYPE == U* ]]; then
		if ! command -v fnm >/dev/null 2>&1; then
			# Prebuilt binary; --skip-shell because this repo owns shell config.
			curl -fsSL https://fnm.vercel.app/install | bash -s -- --skip-shell
		fi
		export PATH="$HOME/.local/share/fnm:$HOME/.local/bin:$PATH"
	fi

	if ! command -v fnm >/dev/null 2>&1; then
		echo "fnm is not installed" >&2
		exit 1
	fi

	eval "$(fnm env --shell bash)"
	if ! command -v node >/dev/null 2>&1 || ! node -e '
		const major = Number(process.versions.node.split(".")[0]);
		process.exit(major >= 24 ? 0 : 1);
	'; then
		echo "${BLUE}System Node is too old; installing Node 24 LTS with fnm${RESTORE}"
		fnm install 24
		fnm default 24
		fnm use 24
	fi

	echo "${BLUE}Installing npm tools${RESTORE}"
	npm config set prefix "$HOME/.local"
	ensure_npm_global() {
		if ! npm list --global --depth=0 "$1" >/dev/null 2>&1; then
			npm install --global "$1"
		fi
	}

	if [[ $SYSTEM_TYPE == U* ]] && ! command -v uv >/dev/null 2>&1; then
		echo "${BLUE}Installing uv through pipx${RESTORE}"
		pipx install uv
	fi

	echo "${BLUE}Installing Rust toolchain${RESTORE}"
	if [[ ! -x "$HOME/.cargo/bin/rustup" ]]; then
		curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
	fi
	# shellcheck source=/dev/null
	if [[ -r "$HOME/.cargo/env" ]]; then
		source "$HOME/.cargo/env"
	fi

	if ! "$HOME/.cargo/bin/rustup" toolchain list 2>/dev/null | grep -q ' (default)$'; then
		"$HOME/.cargo/bin/rustup" toolchain install stable
		"$HOME/.cargo/bin/rustup" default stable
	fi
	# Stable is the default; other installed toolchains are kept and reported.
	"$HOME/.cargo/bin/rustup" default stable
fi

echo "${BLUE}Setting up dotfiles${RESTORE}"
DOTFILES_DIR="$LOCAL_DOTFILES_DIR"
SSH_BOOTSTRAP_NEEDED=false
SSH_WAS_AVAILABLE=true
if [[ -z "$DOTFILES_DIR" && ! -d "$HOME/dotfiles" ]]; then
	# Try SSH first; fall back to HTTPS if no key is registered with GitHub
	SSH_BOOTSTRAP_NEEDED=true
	if ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1 | grep -q "successfully authenticated"; then
		echo "${BLUE}  SSH key detected — cloning via SSH${RESTORE}"
		git clone git@github.com:yisonPylkita/dotfiles.git "$HOME/dotfiles"
		DOTFILES_DIR="$HOME/dotfiles"
		SSH_WAS_AVAILABLE=true
	else
		echo "${BLUE}  No SSH key for GitHub detected — cloning via HTTPS${RESTORE}"
		git clone https://github.com/yisonPylkita/dotfiles "$HOME/dotfiles"
		DOTFILES_DIR="$HOME/dotfiles"
		SSH_WAS_AVAILABLE=false
	fi
else
	if [[ -z "$DOTFILES_DIR" ]]; then
		DOTFILES_DIR="$HOME/dotfiles"
	fi
	# Already cloned, but check SSH availability for the key prompt later
fi

if [[ ! -f "$DOTFILES_DIR/setup-config.sh" ]]; then
	printf 'Error: setup-config.sh is missing from %s\n' "$DOTFILES_DIR" >&2
	exit 1
fi

set +x
if [[ "$GUI_SETUP" == true ]]; then
	bash "$DOTFILES_DIR/setup-config.sh" --gui
else
	bash "$DOTFILES_DIR/setup-config.sh"
fi

if [[ "$GUI_SETUP" == true ]]; then
	echo "${BLUE}Installing Mise-managed CLI tools${RESTORE}"
	export DOTFILES_MISE_BIN="$MISE_BIN"
	cli_status=0
	"$DOTFILES_DIR/bin/dotfiles-cli-install" || cli_status=$?
	if ((cli_status != 0)); then
		printf 'Error: required Mise-managed CLI provisioning failed (exit %s).\n' "$cli_status" >&2
		exit "$cli_status"
	fi
	echo "${BLUE}Configuring OpenCode browser tools${RESTORE}"
	if ! command -v opencode >/dev/null 2>&1; then
		if [[ $SYSTEM_TYPE == "MacOS" ]]; then
			"$BREW_BIN" install opencode || optional_failed=true
		else
			ensure_npm_global @opencode/cli || optional_failed=true
		fi
	fi
	if command -v opencode >/dev/null 2>&1; then
		if ! bash "$HOME/ai-chrome/setup.sh"; then
			printf 'Error: browser setup failed. Retry: bash ~/ai-chrome/setup.sh\n' >&2
			optional_failed=true
		fi
	else
		printf 'Error: OpenCode CLI is not available; skipping browser setup.\n' >&2
		optional_failed=true
	fi
fi

if [[ "$GUI_SETUP" == true ]] && [[ $SYSTEM_TYPE == U* ]]; then
	echo "${BLUE}Setting up fzf shell integration (Ubuntu)${RESTORE}"
	if [[ ! -d "$HOME/.fzf" ]]; then
		git clone --depth 1 https://github.com/junegunn/fzf.git "$HOME/.fzf"
		"$HOME/.fzf/install" --all --key-bindings --completion --no-update-rc
	fi
fi

echo "${BLUE}Ensuring zsh is the login shell.${RESTORE}"
ZSH_BIN="$(command -v zsh)"
LOGIN_USER="$(id -un)"
if [[ $SYSTEM_TYPE == "MacOS" ]]; then
	CONFIGURED_SHELL="$(dscl . -read "/Users/$LOGIN_USER" UserShell | sed 's/^UserShell: //')"
else
	CONFIGURED_SHELL="$(getent passwd "$LOGIN_USER" | awk -F: '{print $7}')"
fi
if [[ -z "$CONFIGURED_SHELL" ]]; then
	printf 'Error: could not determine the configured login shell for %s.\n' "$LOGIN_USER" >&2
	exit 1
fi
if [[ "$(basename "$CONFIGURED_SHELL")" != zsh || ! -x "$CONFIGURED_SHELL" ]] && [[ ! "$CONFIGURED_SHELL" -ef "$ZSH_BIN" ]]; then
	sudo chsh -s "$ZSH_BIN" "$LOGIN_USER"
fi

install_nerd_font() {
	if [[ $SYSTEM_TYPE == "MacOS" ]]; then
		if ! find "$HOME/Library/Fonts" /Library/Fonts -type f -iname 'CaskaydiaCoveNerdFont*.ttf' -print -quit 2>/dev/null | grep -q .; then
			ensure_brew_cask font-caskaydia-cove-nerd-font
		fi
	elif [[ $SYSTEM_TYPE == U* ]]; then
		local FONT_DIR="$HOME/.local/share/fonts"
		mkdir -p "$FONT_DIR"
		if ! find "$FONT_DIR" -type f -iname 'CaskaydiaCoveNerdFont*.ttf' -print -quit | grep -q .; then
			echo "${BLUE}  Downloading CascadiaCode Nerd Font from GitHub...${RESTORE}"
			local TMP_ZIP
			TMP_ZIP="$(mktemp)"
			if ! curl -fsSL "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.4.0/CascadiaCode.zip" -o "$TMP_ZIP"; then
				rm -f "$TMP_ZIP"
				return 1
			fi
			if ! unzip -o -q "$TMP_ZIP" -d "$FONT_DIR"; then
				rm -f "$TMP_ZIP"
				return 1
			fi
			rm -f "$TMP_ZIP"
			fc-cache -fv
			echo "${BLUE}  Font cache updated.${RESTORE}"
		fi
	fi
}

if [[ "$GUI_SETUP" == true ]]; then
	echo "${BLUE}Installing CaskaydiaCove Nerd Font${RESTORE}"
	install_nerd_font
fi

set +x
if [[ -f "$HOME/.config/dotfiles/setup.local.bash" ]]; then
	# shellcheck source=/dev/null
	source "$HOME/.config/dotfiles/setup.local.bash"
fi

# ============================================
# SSH key bootstrap — generate if not present
# ============================================
if [[ "$SSH_BOOTSTRAP_NEEDED" == "true" && "$SSH_WAS_AVAILABLE" == "false" ]]; then
	echo "${BLUE}============================================${RESTORE}"
	echo "${BLUE}🔑  SSH Key Setup${RESTORE}"
	echo "${BLUE}============================================${RESTORE}"
	if [[ ! -f "$HOME/.ssh/id_ed25519" ]]; then
		echo "${BLUE}  No SSH key found. Generating one for you...${RESTORE}"
		mkdir -p "$HOME/.ssh"
		ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519" -N "" -C "$(whoami)@$(hostname)-$(date +%Y-%m-%d)"
		echo ""
		echo "${BLUE}  ✅ New key generated: ~/.ssh/id_ed25519 (empty passphrase)${RESTORE}"
		echo "${BLUE}  📋 Your public key:${RESTORE}"
		echo ""
		cat "$HOME/.ssh/id_ed25519.pub"
	else
		echo "${BLUE}  SSH key exists (~/.ssh/id_ed25519) but isn't registered with GitHub.${RESTORE}"
		echo "${BLUE}  📋 Your public key:${RESTORE}"
		echo ""
		cat "$HOME/.ssh/id_ed25519.pub"
	fi
	echo ""
	echo "${BLUE}  ➡️  Add it to GitHub: https://github.com/settings/keys${RESTORE}"
	echo "${BLUE}============================================${RESTORE}"
fi

if [[ "$optional_failed" == true ]]; then
	printf '\nCore setup completed, but optional steps failed.\n' >&2
	exit 1
fi

echo "${BLUE}All done. Type 'zsh' to launch your shell.${RESTORE}"
