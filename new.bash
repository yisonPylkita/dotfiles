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
# that case fnm installs a newer LTS. Rust tools are installed as prebuilt
# binaries through cargo-binstall, never compiled locally.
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
OPTIONAL_FAILURE_LABELS=()
OPTIONAL_FAILURE_RETRIES=()

record_optional_failure() {
	OPTIONAL_FAILURE_LABELS+=("$1")
	OPTIONAL_FAILURE_RETRIES+=("$2")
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
	# Both Apple Silicon and Intel installations may be missing from PATH.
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

MISE_MIN_VERSION="2026.12.0"
MISE_SYSTEM_BIN="${DOTFILES_MISE_SYSTEM_BIN:-/usr/bin/mise}"
MISE_APT_KEYRING_PATH="${DOTFILES_MISE_APT_KEYRING:-/etc/apt/keyrings/mise-archive-keyring.asc}"
MISE_APT_SOURCE_PATH="${DOTFILES_MISE_APT_SOURCE:-/etc/apt/sources.list.d/mise.list}"
MISE_APT_SIGNER_SHA256="91c72340c5cc84ae2ba98c1070083feacf789b0a4a3d34b2416147769e475d96"
MISE_BIN=''
MISE_FOUND_VERSION=''

file_sha256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | awk '{print $1}'
	else
		shasum -a 256 "$1" | awk '{print $1}'
	fi
}

version_ge() {
	local have="$1"
	local want="$2"
	local h1 h2 h3 w1 w2 w3
	IFS=. read -r h1 h2 h3 <<< "$have"
	IFS=. read -r w1 w2 w3 <<< "$want"
	h1=$((10#${h1:-0}))
	h2=$((10#${h2:-0}))
	h3=$((10#${h3:-0}))
	w1=$((10#${w1:-0}))
	w2=$((10#${w2:-0}))
	w3=$((10#${w3:-0}))
	if ((h1 != w1)); then
		((h1 > w1))
		return
	fi
	if ((h2 != w2)); then
		((h2 > w2))
		return
	fi
	((h3 >= w3))
}

mise_is_compatible() {
	local candidate="$1"
	local output version help_output
	[[ -x "$candidate" ]] || return 1
	output="$("$candidate" --version 2>/dev/null || true)"
	version="${output%% *}"
	version="${version#v}"
	[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
	version_ge "$version" "$MISE_MIN_VERSION" || return 1
	help_output="$("$candidate" upgrade --help 2>/dev/null || true)"
	case "$help_output" in
		*--global*) ;;
		*) return 1 ;;
	esac
	case "$help_output" in
		*--dry-run*) ;;
		*) return 1 ;;
	esac
	MISE_FOUND_VERSION="$version"
	return 0
}

find_existing_mise() {
	local candidate
	local old_ifs
	MISE_FOUND_VERSION=''
	if [[ "${DOTFILES_MISE_SEARCH_PATHS+set}" == set ]]; then
		old_ifs="$IFS"
		IFS=:
		for candidate in $DOTFILES_MISE_SEARCH_PATHS; do
			IFS="$old_ifs"
			if [[ -n "$candidate" && -x "$candidate" ]] && mise_is_compatible "$candidate"; then
				MISE_BIN="$candidate"
				return 0
			fi
			IFS=:
		done
		IFS="$old_ifs"
		return 1
	fi
	candidate="$(command -v mise 2>/dev/null || true)"
	if [[ -n "$candidate" ]] && mise_is_compatible "$candidate"; then
		MISE_BIN="$candidate"
		return 0
	fi
	for candidate in \
		/opt/homebrew/bin/mise \
		/usr/local/bin/mise \
		/home/linuxbrew/.linuxbrew/bin/mise \
		"$MISE_SYSTEM_BIN" \
		"$HOME/.local/bin/mise" \
		"$HOME/.cargo/bin/mise"; do
		if [[ -n "$candidate" && -x "$candidate" ]] && mise_is_compatible "$candidate"; then
			MISE_BIN="$candidate"
			return 0
		fi
	done
	return 1
}

ensure_mise_apt_repo() {
	local source_line="deb [signed-by=$MISE_APT_KEYRING_PATH] https://mise.jdx.dev/deb stable main"
	local source_ok=false
	local key_ok=false
	local changed=false
	local actual_hash source_content tmpdir
	if [[ -f "$MISE_APT_SOURCE_PATH" ]]; then
		source_content="$(cat "$MISE_APT_SOURCE_PATH" 2>/dev/null || true)"
		if [[ "$source_content" != "$source_line" ]]; then
			printf 'Error: existing Mise APT source differs from expected: %s\n' "$MISE_APT_SOURCE_PATH" >&2
			printf 'Expected: %s\n' "$source_line" >&2
			return 1
		fi
		source_ok=true
	fi
	if [[ -f "$MISE_APT_KEYRING_PATH" ]]; then
		actual_hash="$(file_sha256 "$MISE_APT_KEYRING_PATH" 2>/dev/null || true)"
		if [[ "$actual_hash" != "$MISE_APT_SIGNER_SHA256" ]]; then
			printf 'Error: existing Mise APT keyring does not match the expected checksum: %s\n' "$MISE_APT_KEYRING_PATH" >&2
			return 1
		fi
		key_ok=true
	fi
	if [[ "$source_ok" == true && "$key_ok" == true ]]; then
		return 0
	fi
	tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-mise-apt.XXXXXX")"
	if [[ "$key_ok" != true ]]; then
		if ! curl -fsSL https://mise.jdx.dev/gpg-key.pub -o "$tmpdir/mise-archive-keyring.asc"; then
			printf 'Error: failed to download the Mise APT signing key.\n' >&2
			rm -rf "$tmpdir"
			return 1
		fi
		actual_hash="$(file_sha256 "$tmpdir/mise-archive-keyring.asc" 2>/dev/null || true)"
		if [[ "$actual_hash" != "$MISE_APT_SIGNER_SHA256" ]]; then
			printf 'Error: downloaded Mise APT signing key failed SHA-256 verification.\n' >&2
			rm -rf "$tmpdir"
			return 1
		fi
		if ! sudo mkdir -p "$(dirname "$MISE_APT_KEYRING_PATH")" || \
			! sudo install -m 0644 "$tmpdir/mise-archive-keyring.asc" "$MISE_APT_KEYRING_PATH"; then
			printf 'Error: failed to install the Mise APT signing key at %s.\n' "$MISE_APT_KEYRING_PATH" >&2
			rm -rf "$tmpdir"
			return 1
		fi
		changed=true
	fi
	if [[ "$source_ok" != true ]]; then
		printf '%s\n' "$source_line" > "$tmpdir/mise.list"
		if ! sudo mkdir -p "$(dirname "$MISE_APT_SOURCE_PATH")" || \
			! sudo install -m 0644 "$tmpdir/mise.list" "$MISE_APT_SOURCE_PATH"; then
			printf 'Error: failed to install the Mise APT source at %s.\n' "$MISE_APT_SOURCE_PATH" >&2
			rm -rf "$tmpdir"
			return 1
		fi
		changed=true
	fi
	rm -rf "$tmpdir"
	if [[ "$changed" == true ]]; then
		if ! sudo apt-get update; then
			printf 'Error: apt-get update failed after adding the Mise APT repository.\n' >&2
			return 1
		fi
		APT_INDEXES_REFRESHED=true
	fi
	return 0
}

ensure_mise_linux() {
	if find_existing_mise; then
		printf 'Using Mise %s at %s\n' "$MISE_FOUND_VERSION" "$MISE_BIN"
		return 0
	fi
	ensure_mise_apt_repo || return 1
	if ! apt_package_installed mise || [[ ! -x "$MISE_SYSTEM_BIN" ]] || ! mise_is_compatible "$MISE_SYSTEM_BIN"; then
		refresh_apt_indexes_if_needed
		sudo apt-get install -y mise
	fi
	if [[ -x "$MISE_SYSTEM_BIN" ]] && mise_is_compatible "$MISE_SYSTEM_BIN"; then
		MISE_BIN="$MISE_SYSTEM_BIN"
	elif find_existing_mise; then
		:
	else
		printf 'Error: installed Mise is not compatible (requires >= %s).\n' "$MISE_MIN_VERSION" >&2
		return 1
	fi
	printf 'Installed Mise %s at %s\n' "$MISE_FOUND_VERSION" "$MISE_BIN"
}

ensure_mise_macos() {
	if find_existing_mise; then
		printf 'Using Mise %s at %s\n' "$MISE_FOUND_VERSION" "$MISE_BIN"
		return 0
	fi
	if brew_formula_installed mise; then
		"$BREW_BIN" upgrade --force-bottle mise
	else
		"$BREW_BIN" install --force-bottle mise
	fi
	local prefix candidate
	prefix="$("$BREW_BIN" --prefix mise 2>/dev/null || true)"
	candidate=''
	if [[ -n "$prefix" && -x "$prefix/bin/mise" ]]; then
		candidate="$prefix/bin/mise"
	fi
	if [[ -z "$candidate" ]]; then
		if find_existing_mise; then
			candidate="$MISE_BIN"
		fi
	fi
	if [[ -z "$candidate" ]] || ! mise_is_compatible "$candidate"; then
		printf 'Error: Homebrew did not provide a compatible Mise (>= %s) at %s.\n' "$MISE_MIN_VERSION" "${candidate:-unknown}" >&2
		return 1
	fi
	MISE_BIN="$candidate"
	printf 'Installed Mise %s at %s\n' "$MISE_FOUND_VERSION" "$MISE_BIN"
}

ensure_mise() {
	if [[ $SYSTEM_TYPE == "MacOS" ]]; then
		ensure_mise_macos
	else
		ensure_mise_linux
	fi
	local resolved
	resolved="$(command -v mise 2>/dev/null || true)"
	if [[ -n "$resolved" && "$resolved" != "$MISE_BIN" ]] && ! mise_is_compatible "$resolved"; then
		printf 'Error: incompatible mise at %s shadows supported Mise at %s; update or remove the older copy.\n' "$resolved" "$MISE_BIN" >&2
		return 1
	fi
	export DOTFILES_MISE_BIN="$MISE_BIN"
	return 0
}

if [[ $SYSTEM_TYPE == U* ]]; then
	echo "${BLUE}Ensuring basic system packages (apt)${RESTORE}"
	ensure_apt_packages \
		zsh tmux jq htop curl git ca-certificates unzip

	if [[ "$GUI_SETUP" == true ]]; then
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
	ensure_homebrew
	echo "${BLUE}Ensuring basic CLI tools (brew)${RESTORE}"
	ensure_brew_formulas zsh tmux jq htop
	if [[ "$GUI_SETUP" == true ]]; then
		echo "${BLUE}Ensuring development CLI tools (brew)${RESTORE}"
		ensure_brew_formulas \
			neovim fzf git-lfs python node fnm direnv uv \
			cargo-binstall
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

	if [[ $SYSTEM_TYPE == U* ]] && ! command -v cargo-binstall >/dev/null 2>&1; then
		echo "${BLUE}Installing cargo-binstall (prebuilt)${RESTORE}"
		curl -L --proto '=https' --tlsv1.2 -sSf \
			https://raw.githubusercontent.com/cargo-bins/cargo-binstall/main/install-from-binstall-release.sh | bash
	fi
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

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
if [[ "$CONFIG_HOME" != /* ]]; then
	CONFIG_HOME="$HOME/.config"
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
	opencode_install_status=0
	if [[ $SYSTEM_TYPE == "MacOS" ]]; then
		opencode_install_retry='brew install opencode'
	else
		opencode_install_retry='npm install --global @opencode/cli'
	fi
	if ! command -v opencode >/dev/null 2>&1; then
		if [[ $SYSTEM_TYPE == "MacOS" ]]; then
			"$BREW_BIN" install opencode || opencode_install_status=$?
		else
			ensure_npm_global @opencode/cli || opencode_install_status=$?
		fi
	fi
	opencode_setup_retry="bash \"$DOTFILES_DIR/bin/dotfiles-opencode-setup\""
	if ((opencode_install_status != 0)); then
		if command -v opencode >/dev/null 2>&1; then
			record_optional_failure "OpenCode CLI installation" "$opencode_install_retry"
			opencode_setup_status=0
			bash "$DOTFILES_DIR/bin/dotfiles-opencode-setup" || opencode_setup_status=$?
			if ((opencode_setup_status != 0)); then
				record_optional_failure "OpenCode browser tools setup" "$opencode_setup_retry"
			fi
		else
			record_optional_failure \
				"OpenCode CLI installation and browser tools setup" \
				"$opencode_install_retry && $opencode_setup_retry"
		fi
	elif command -v opencode >/dev/null 2>&1; then
		opencode_setup_status=0
		bash "$DOTFILES_DIR/bin/dotfiles-opencode-setup" || opencode_setup_status=$?
		if ((opencode_setup_status != 0)); then
			record_optional_failure "OpenCode browser tools setup" "$opencode_setup_retry"
		fi
	else
		record_optional_failure \
			"OpenCode CLI installation" \
			"$opencode_install_retry && $opencode_setup_retry"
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
	echo "${BLUE}  ➡️  Add it to GitHub: https://github.com/settings/ssh/new${RESTORE}"
	echo "${BLUE}  🔗 Or manage all keys at:  https://github.com/settings/keys${RESTORE}"
	echo "${BLUE}============================================${RESTORE}"
fi

if (( ${#OPTIONAL_FAILURE_LABELS[@]} > 0 )); then
	{
		printf '\n%sCore setup completed, but optional steps failed:%s\n' "$BLUE" "$RESTORE"
		for ((failure_index = 0; failure_index < ${#OPTIONAL_FAILURE_LABELS[@]}; failure_index++)); do
			printf '  - %s\n    Retry: %s\n' \
				"${OPTIONAL_FAILURE_LABELS[$failure_index]}" \
				"${OPTIONAL_FAILURE_RETRIES[$failure_index]}"
		done
		printf 'Fix the failed optional step(s) and run the retry command(s) above.\n'
	} >&2
	exit 1
fi

echo "${BLUE}All done. Type 'zsh' to launch your shell.${RESTORE}"
