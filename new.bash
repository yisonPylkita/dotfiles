#!/usr/bin/env bash

# Script for setting up a new Unix environment.
# Supported: Ubuntu 26.04 LTS and macOS.
#
# By default this installs a minimal terminal environment for a server or a
# fresh machine. Pass --gui to install the full interactive development
# environment: editors, language runtimes, AI and browser tooling, the GUI
# terminal, and the Nerd Font.
#
# System packages come from the operating system:
#   macOS: Homebrew
#   Ubuntu: apt
# Python comes from the system package manager. Rust is managed by rustup,
# and the remaining CLI tools and Node.js are prebuilt Mise-managed binaries.
#
# Usage:
#   bash new.bash
#   bash new.bash --gui
#   bash new.bash --dufs
#   bash new.bash --warp
#   bash <(curl -fsSL https://yisonpylkita.github.io/new.bash)
#   bash <(curl -fsSL https://yisonpylkita.github.io/new.bash) --gui

GUI_SETUP=false
DUFS_SETUP=false
WARP_SETUP=false
while (( $# > 0 )); do
	case "$1" in
		--gui)
			GUI_SETUP=true
			shift
			;;
		--dufs)
			DUFS_SETUP=true
			shift
			;;
		--warp)
			WARP_SETUP=true
			shift
			;;
		--help|-h)
			printf 'Usage: bash ./new.bash [--gui] [--dufs] [--warp]\n'
			printf '  --gui          Add Ghostty, fonts, browser integration and macOS video playback.\n'
			printf '  --dufs         Share ~/Downloads/dufs on all IPv4 interfaces without authentication via Mise-managed dufs.\n'
			printf '  --warp         Install the Cloudflare WARP client without registering or connecting it.\n'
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
set -o pipefail

export CARGO_HOME="$HOME/.cargo"
export RUSTUP_HOME="$HOME/.rustup"
export CARGO_INSTALL_ROOT="$HOME/.cargo"
unset RUSTUP_TOOLCHAIN
export PATH="$HOME/.cargo/bin:$HOME/.local/bin:$PATH"
cd "$HOME"

export DEBIAN_FRONTEND=noninteractive
APT_KEYRINGS_DIR="${APT_KEYRINGS_DIR:-/etc/apt/keyrings}"
APT_SOURCES_DIR="${APT_SOURCES_DIR:-/etc/apt/sources.list.d}"

RESTORE=$(echo -en '\033[0m')
BLUE=$(echo -en '\033[01;34m')
optional_failed=false

sync_ai_chrome() {
	local dest="$HOME/ai-chrome"
	local top remote git_dir status
	if [[ ! -e "$dest" && ! -L "$dest" ]]; then
		git clone --branch main https://github.com/yisonPylkita/ai-chrome.git "$dest" || return 1
		[[ -f "$dest/setup.sh" ]] || { printf 'Error: %s is missing setup.sh.\n' "$dest" >&2; return 1; }
		return
	fi
	[[ -d "$dest" && ! -L "$dest" ]] || { printf 'Error: %s is not a Git checkout.\n' "$dest" >&2; return 1; }
	(
		cd "$dest" || exit 1
		top="$(git rev-parse --show-toplevel 2>/dev/null)" || { printf 'Error: %s is not a Git checkout.\n' "$dest" >&2; exit 1; }
		[[ "$(cd -P "$top" && pwd -P)" == "$(pwd -P)" ]] || { printf 'Error: %s is not the expected Git repository root.\n' "$dest" >&2; exit 1; }
		remote="$(git config --get remote.origin.url 2>/dev/null)" || { printf 'Error: %s has no origin remote.\n' "$dest" >&2; exit 1; }
		remote="${remote%/}"
		remote="${remote%.git}"
		case "$remote" in
			https://github.com/yisonPylkita/ai-chrome|git@github.com:yisonPylkita/ai-chrome|ssh://git@github.com/yisonPylkita/ai-chrome) ;;
			*) printf 'Error: %s has an unexpected origin remote: %s\n' "$dest" "$remote" >&2; exit 1 ;;
		esac
		[[ "$(git symbolic-ref --quiet --short HEAD 2>/dev/null)" == main ]] || { printf 'Error: %s must be on branch main.\n' "$dest" >&2; exit 1; }
		git_dir="$(git rev-parse --absolute-git-dir)" || exit 1
		if [[ -e "$git_dir/index.lock" || -e "$git_dir/MERGE_HEAD" || -e "$git_dir/CHERRY_PICK_HEAD" || -e "$git_dir/REVERT_HEAD" || -e "$git_dir/BISECT_LOG" || -d "$git_dir/rebase-merge" || -d "$git_dir/rebase-apply" ]]; then
			printf 'Error: %s has a Git operation in progress.\n' "$dest" >&2
			exit 1
		fi
		status="$(git status --porcelain --untracked-files=all)" || { printf 'Error: git status failed in %s.\n' "$dest" >&2; exit 1; }
		[[ -z "$status" ]] || { printf 'Error: %s contains local changes. Resolve them manually with git status.\n' "$dest" >&2; exit 1; }
		git fetch origin main || { printf 'Error: cannot fetch ai-chrome main for %s.\n' "$dest" >&2; exit 1; }
		git merge-base --is-ancestor HEAD FETCH_HEAD || { printf 'Error: %s has unpublished or divergent commits. Resolve them manually.\n' "$dest" >&2; exit 1; }
		git merge --ff-only FETCH_HEAD || { printf 'Error: cannot fast-forward %s.\n' "$dest" >&2; exit 1; }
		[[ -f setup.sh ]] || { printf 'Error: %s is missing setup.sh.\n' "$dest" >&2; exit 1; }
	)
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
	local status
	status="$(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null || true)"
	[[ "$status" == ?i* ]]
}

apt_package_available() {
	apt-cache show "$1" >/dev/null 2>&1
}

APT_INDEXES_REFRESHED=false

refresh_apt_indexes_if_needed() {
	if [[ "$APT_INDEXES_REFRESHED" == false ]]; then
		if ! sudo apt-get update; then
			printf 'Error: apt-get update failed.\n' >&2
			return 1
		fi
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
		if ! refresh_apt_indexes_if_needed; then
			return 1
		fi
		if ! sudo apt-get install -y "${missing[@]}"; then
			printf 'Error: apt-get install failed for: %s\n' "${missing[*]}" >&2
			return 1
		fi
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
	local keyring_path="$APT_KEYRINGS_DIR/mise-archive-keyring.asc"
	local list_path="$APT_SOURCES_DIR/mise.list"
	if [[ ! -s "$keyring_path" ]]; then
		tmp="$(mktemp)"
		if ! curl -fsSL https://mise.jdx.dev/gpg-key.pub -o "$tmp"; then
			rm -f "$tmp"
			printf 'Error: failed to download the Mise apt key.\n' >&2
			return 1
		fi
		if [[ ! -s "$tmp" ]]; then
			rm -f "$tmp"
			printf 'Error: downloaded Mise apt key is empty.\n' >&2
			return 1
		fi
		if ! sudo mkdir -p "$APT_KEYRINGS_DIR" ||
			! sudo install -m 0644 "$tmp" "${keyring_path}.new" ||
			! sudo mv -f "${keyring_path}.new" "$keyring_path"; then
			rm -f "$tmp"
			sudo rm -f "${keyring_path}.new" 2>/dev/null || true
			printf 'Error: failed to install the Mise apt key.\n' >&2
			return 1
		fi
		rm -f "$tmp"
		changed=true
	fi
	if [[ ! -s "$list_path" ]]; then
		tmp="$(mktemp)"
		printf 'deb [signed-by=%s] https://mise.jdx.dev/deb stable main\n' "$keyring_path" > "$tmp"
		if ! sudo mkdir -p "$APT_SOURCES_DIR" ||
			! sudo install -m 0644 "$tmp" "${list_path}.new" ||
			! sudo mv -f "${list_path}.new" "$list_path"; then
			rm -f "$tmp"
			sudo rm -f "${list_path}.new" 2>/dev/null || true
			printf 'Error: failed to install the Mise apt source.\n' >&2
			return 1
		fi
		rm -f "$tmp"
		changed=true
	fi
	if [[ "$changed" == true ]]; then
		if ! sudo apt-get update; then
			printf 'Error: apt-get update failed for the Mise repository.\n' >&2
			return 1
		fi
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

cloudflare_warp_keyring_valid() {
	local keyring="$1"
	[[ -s "$keyring" ]] || return 1
	gpg --list-packets "$keyring" >/dev/null 2>&1
}

ensure_cloudflare_warp_apt_repo() {
	local changed=false
	local tmp_dir
	local codename
	local keyring_path="$APT_KEYRINGS_DIR/cloudflare-warp-archive-keyring.gpg"
	local list_path="$APT_SOURCES_DIR/cloudflare-warp.list"
	local key_valid=false
	local list_valid=false
	if ! command -v gpg >/dev/null 2>&1; then
		ensure_apt_packages gnupg
	fi
	if cloudflare_warp_keyring_valid "$keyring_path"; then
		key_valid=true
	fi
	if [[ -s "$list_path" ]]; then
		list_valid=true
	fi
	if [[ "$key_valid" == false || "$list_valid" == false ]]; then
		tmp_dir="$(mktemp -d)"
		if [[ "$key_valid" == false ]]; then
			if ! curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg -o "$tmp_dir/pubkey.asc"; then
				rm -rf "$tmp_dir"
				printf 'Error: failed to download the Cloudflare WARP apt key.\n' >&2
				return 1
			fi
			if [[ ! -s "$tmp_dir/pubkey.asc" ]]; then
				rm -rf "$tmp_dir"
				printf 'Error: downloaded Cloudflare WARP apt key is empty.\n' >&2
				return 1
			fi
			if ! gpg --yes --dearmor --output "$tmp_dir/keyring.gpg" "$tmp_dir/pubkey.asc"; then
				rm -rf "$tmp_dir"
				printf 'Error: failed to dearmor the Cloudflare WARP apt key.\n' >&2
				return 1
			fi
			if ! cloudflare_warp_keyring_valid "$tmp_dir/keyring.gpg"; then
				rm -rf "$tmp_dir"
				printf 'Error: Cloudflare WARP apt key is invalid.\n' >&2
				return 1
			fi
			if ! sudo mkdir -p "$APT_KEYRINGS_DIR" ||
				! sudo install -m 0644 "$tmp_dir/keyring.gpg" "${keyring_path}.new" ||
				! sudo mv -f "${keyring_path}.new" "$keyring_path"; then
				rm -rf "$tmp_dir"
				sudo rm -f "${keyring_path}.new" 2>/dev/null || true
				printf 'Error: failed to install the Cloudflare WARP apt keyring.\n' >&2
				return 1
			fi
			changed=true
		fi
		if [[ "$list_valid" == false ]]; then
			if command -v lsb_release >/dev/null 2>&1; then
				codename="$(lsb_release -sc 2>/dev/null || true)"
			fi
			if [[ -z "$codename" && -r /etc/os-release ]]; then
				codename="$(
					# shellcheck source=/dev/null
					. /etc/os-release
					printf '%s' "${VERSION_CODENAME:-}"
				)"
			fi
			if [[ -z "$codename" ]]; then
				rm -rf "$tmp_dir"
				printf 'Error: could not determine the Ubuntu codename for the Cloudflare WARP repository.\n' >&2
				return 1
			fi
			printf 'deb [signed-by=%s] https://pkg.cloudflareclient.com/ %s main\n' "$keyring_path" "$codename" > "$tmp_dir/cloudflare-warp.list"
			if ! sudo mkdir -p "$APT_SOURCES_DIR" ||
				! sudo install -m 0644 "$tmp_dir/cloudflare-warp.list" "${list_path}.new" ||
				! sudo mv -f "${list_path}.new" "$list_path"; then
				rm -rf "$tmp_dir"
				sudo rm -f "${list_path}.new" 2>/dev/null || true
				printf 'Error: failed to install the Cloudflare WARP apt source.\n' >&2
				return 1
			fi
			changed=true
		fi
		rm -rf "$tmp_dir"
	fi
	if [[ "$changed" == true ]]; then
		if ! sudo apt-get update; then
			printf 'Error: apt-get update failed for the Cloudflare WARP repository.\n' >&2
			return 1
		fi
		APT_INDEXES_REFRESHED=true
	fi
}

install_cloudflare_warp() {
	if [[ $SYSTEM_TYPE == "MacOS" ]]; then
		ensure_brew_cask cloudflare-warp
		printf 'Cloudflare WARP is installed but not registered or connected. Use the WARP app or run warp-cli --accept-tos registration new, then warp-cli --accept-tos connect.\n'
	else
		ensure_cloudflare_warp_apt_repo
		if ! apt_package_installed cloudflare-warp; then
			if ! refresh_apt_indexes_if_needed; then
				return 1
			fi
			if ! sudo apt-get install -y cloudflare-warp; then
				printf 'Error: failed to install the cloudflare-warp package.\n' >&2
				return 1
			fi
		fi
		printf 'Cloudflare WARP is installed but not registered or connected. Run warp-cli --accept-tos registration new, then warp-cli --accept-tos connect.\n'
	fi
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

if [[ "$DUFS_SETUP" == true ]]; then
	DUFS_PORT="${DUFS_PORT:-8010}"
	if [[ ! "$DUFS_PORT" =~ ^[0-9]+$ ]] || (( 10#$DUFS_PORT < 1 || 10#$DUFS_PORT > 65535 )); then
		printf 'Error: DUFS_PORT must be a numeric port: %s\n' "$DUFS_PORT" >&2
		exit 64
	fi
fi

if [[ $SYSTEM_TYPE == U* ]]; then
	echo "${BLUE}Ensuring development packages (apt)${RESTORE}"
	ensure_apt_packages \
		zsh curl git ca-certificates unzip \
		cmake build-essential pkg-config libssl-dev \
		python3
else
	ensure_homebrew
	echo "${BLUE}Ensuring development CLI tools (brew)${RESTORE}"
	ensure_brew_formulas zsh python
fi

echo "${BLUE}Ensuring Mise${RESTORE}"
ensure_mise

if [[ "$GUI_SETUP" == true ]]; then
	sync_ai_chrome || exit 1
	if [[ $SYSTEM_TYPE == U* ]]; then
		ensure_apt_packages fontconfig
		if ! refresh_apt_indexes_if_needed; then
			exit 1
		fi
		if apt_package_available ghostty; then
			ensure_apt_packages ghostty
		else
			echo "${BLUE}Ghostty is unavailable in apt; skipping.${RESTORE}"
		fi
	else
		ensure_brew_formulas mpv
		ensure_brew_cask ghostty
	fi
fi

if [[ "$WARP_SETUP" == true ]]; then
	echo "${BLUE}Installing Cloudflare WARP${RESTORE}"
	install_cloudflare_warp
fi

if ! git config --global --get init.defaultBranch >/dev/null 2>&1; then
	git config --global init.defaultBranch main
fi

echo "${BLUE}Installing Rust toolchain${RESTORE}"
if [[ ! -x "$HOME/.cargo/bin/rustup" ]]; then
	curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
fi
# shellcheck source=/dev/null
if [[ -r "$HOME/.cargo/env" ]]; then
	source "$HOME/.cargo/env"
fi

rustup_toolchains="$("$HOME/.cargo/bin/rustup" toolchain list 2>/dev/null || true)"
if [[ "$rustup_toolchains" != *" (default)"* ]]; then
	"$HOME/.cargo/bin/rustup" toolchain install stable
	"$HOME/.cargo/bin/rustup" default stable
fi
unset rustup_toolchains
# Stable is the default; other installed toolchains are kept and reported.
"$HOME/.cargo/bin/rustup" default stable

echo "${BLUE}Setting up dotfiles${RESTORE}"
DOTFILES_DIR="$LOCAL_DOTFILES_DIR"
SSH_BOOTSTRAP_NEEDED=false
SSH_WAS_AVAILABLE=true
if [[ -z "$DOTFILES_DIR" && ! -d "$HOME/dotfiles" ]]; then
	# Try SSH first; fall back to HTTPS if no key is registered with GitHub
	SSH_BOOTSTRAP_NEEDED=true
	ssh_probe_output="$(ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1 || true)"
	if [[ "$ssh_probe_output" == *"successfully authenticated"* ]]; then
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
	unset ssh_probe_output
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

setup_config_args=()
if [[ "$GUI_SETUP" == true ]]; then
	setup_config_args+=(--gui)
fi
if [[ "$DUFS_SETUP" == true ]]; then
	setup_config_args+=(--dufs)
fi
bash "$DOTFILES_DIR/setup-config.sh" "${setup_config_args[@]}"

echo "${BLUE}Installing Mise-managed CLI tools${RESTORE}"
"$DOTFILES_DIR/bin/dotfiles-cli-install"
mise_data_dir="${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}"
"$MISE_BIN" reshim
export PATH="$mise_data_dir/shims:$PATH"

echo "${BLUE}Configuring npm${RESTORE}"
npm config set prefix "$HOME/.local"

if command -v git-lfs >/dev/null 2>&1; then
	git lfs install
fi

if [[ "$GUI_SETUP" == true ]]; then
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
		if [[ -z "$(find "$HOME/Library/Fonts" /Library/Fonts -type f -iname 'CaskaydiaCoveNerdFont*.ttf' -print -quit 2>/dev/null)" ]]; then
			ensure_brew_cask font-caskaydia-cove-nerd-font
		fi
	elif [[ $SYSTEM_TYPE == U* ]]; then
		local FONT_DIR="$HOME/.local/share/fonts"
		mkdir -p "$FONT_DIR"
		if [[ -z "$(find "$FONT_DIR" -type f -iname 'CaskaydiaCoveNerdFont*.ttf' -print -quit)" ]]; then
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

install_dufs_service() {
	local label="local.dotfiles.dufs"
	local domain
	local plist="$HOME/Library/LaunchAgents/$label.plist"
	local dufs_bin serve_dir tmp_plist attempt launchctl_status
	domain="gui/$(id -u)"
	dufs_bin="$(command -v dufs 2>/dev/null || true)"
	serve_dir="$HOME/Downloads/dufs"
	if [[ -z "$dufs_bin" || ! -x "$dufs_bin" ]]; then
		printf 'Error: dufs is not installed. Run setup with --dufs and ensure Mise installed github:sigoden/dufs.\n' >&2
		return 1
	fi
	mkdir -p "$serve_dir" "${plist%/*}"
	tmp_plist="$(mktemp)"
	cat > "$tmp_plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$label</string>
	<key>ProgramArguments</key>
	<array>
		<string>$dufs_bin</string>
		<string>-b</string>
		<string>0.0.0.0</string>
		<string>-p</string>
		<string>$DUFS_PORT</string>
		<string>--allow-archive</string>
		<string>--allow-search</string>
		<string>--compress</string>
		<string>none</string>
		<string>--hidden</string>
		<string>.*,*.parts</string>
		<string>$serve_dir</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>StandardOutPath</key>
	<string>$HOME/Library/Logs/dufs.out.log</string>
	<key>StandardErrorPath</key>
	<string>$HOME/Library/Logs/dufs.err.log</string>
	<key>ProcessType</key>
	<string>Background</string>
</dict>
</plist>
EOF
	if [[ -f "$plist" ]] && cmp -s "$tmp_plist" "$plist"; then
		rm -f "$tmp_plist"
	else
		launchctl bootout "$domain/$label" 2>/dev/null || true
		if ! install -m 0644 "$tmp_plist" "$plist"; then
			rm -f "$tmp_plist"
			printf 'Error: could not write %s\n' "$plist" >&2
			return 1
		fi
		rm -f "$tmp_plist"
	fi
	if ! launchctl print "$domain/$label" >/dev/null 2>&1; then
		launchctl enable "$domain/$label" 2>/dev/null || true
		if ! launchctl bootstrap "$domain" "$plist"; then
			printf 'Error: could not load dufs LaunchAgent %s\n' "$label" >&2
			return 1
		fi
	fi
	for ((attempt = 0; attempt < 10; attempt++)); do
		launchctl_status="$(launchctl print "$domain/$label" 2>/dev/null || true)"
		if [[ "$launchctl_status" == *"state = running"* ]] && curl -fsS -m 2 -o /dev/null "http://127.0.0.1:${DUFS_PORT}/"; then
			return 0
		fi
		sleep 0.5
	done
	printf 'Error: dufs LaunchAgent %s is not responding on port %s.\n' "$label" "$DUFS_PORT" >&2
	return 1
}

install_dufs_service_linux() {
	local service_dir="$HOME/.config/systemd/user"
	local service_file="$service_dir/dufs.service"
	local dufs_bin serve_dir tmp_service attempt changed=false
	dufs_bin="$(command -v dufs 2>/dev/null || true)"
	if [[ -z "$dufs_bin" || ! -x "$dufs_bin" ]]; then
		printf 'Error: dufs is not installed. Run setup with --dufs and ensure Mise installed github:sigoden/dufs.\n' >&2
		return 1
	fi
	serve_dir="$HOME/Downloads/dufs"
	mkdir -p "$serve_dir" "$service_dir"
	tmp_service="$(mktemp)"
	cat > "$tmp_service" <<EOF
[Unit]
Description=dotfiles dufs file server
After=network.target

[Service]
Type=simple
ExecStart=$dufs_bin -b 0.0.0.0 -p $DUFS_PORT --allow-archive --allow-search --compress none --hidden .*,*.parts "$serve_dir"
Restart=on-failure

[Install]
WantedBy=default.target
EOF
	if [[ -f "$service_file" ]] && cmp -s "$tmp_service" "$service_file"; then
		rm -f "$tmp_service"
	else
		if ! install -m 0644 "$tmp_service" "$service_file"; then
			rm -f "$tmp_service"
			printf 'Error: could not write %s\n' "$service_file" >&2
			return 1
		fi
		rm -f "$tmp_service"
		changed=true
		if ! systemctl --user daemon-reload; then
			printf 'Error: systemctl --user daemon-reload failed.\n' >&2
			return 1
		fi
	fi
	if ! sudo loginctl enable-linger "$(id -un)"; then
		printf 'Error: could not enable systemd lingering for dufs.service.\n' >&2
		return 1
	fi
	if ! systemctl --user enable --now dufs.service; then
		printf 'Error: could not enable dufs.service.\n' >&2
		return 1
	fi
	if [[ "$changed" == true ]] && ! systemctl --user restart dufs.service; then
		printf 'Error: could not restart dufs.service.\n' >&2
		return 1
	fi
	for ((attempt = 0; attempt < 10; attempt++)); do
		if systemctl --user is-active --quiet dufs.service && curl -fsS -m 2 -o /dev/null "http://127.0.0.1:${DUFS_PORT}/"; then
			return 0
		fi
		sleep 0.5
	done
	printf 'Error: dufs.service is not responding on port %s.\n' "$DUFS_PORT" >&2
	return 1
}

install_mpv_defaults() {
	local app="$HOME/Applications/mpv.app"
	local plist="$HOME/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist"
	local mpv_bin document_types handlers
	local lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
	local extensions='["mp4","mkv","avi","mov","webm","m4v","flv","wmv","mpeg","mpg","m2ts","3gp","ogv","vob","asf","divx"]'
	local utis='[
		"public.mpeg-4",
		"local.dotfiles.mkv",
		"public.avi",
		"com.apple.quicktime-movie",
		"org.webmproject.webm",
		"com.apple.m4v-video",
		"com.adobe.flash.video",
		"com.microsoft.windows-media-wmv",
		"public.mpeg",
		"public.avchd-mpeg-2-transport-stream",
		"public.3gpp",
		"org.xiph.ogv",
		"local.dotfiles.vob",
		"com.microsoft.advanced-systems-format",
		"local.dotfiles.divx"
	]'
	local imported='[
		{"UTTypeIdentifier":"local.dotfiles.mkv","UTTypeDescription":"Matroska Video","UTTypeIconFile":"document","UTTypeConformsTo":["public.movie"],"UTTypeTagSpecification":{"public.filename-extension":["mkv"],"public.mime-type":["video/x-matroska"]}},
		{"UTTypeIdentifier":"local.dotfiles.vob","UTTypeDescription":"DVD Video Object","UTTypeIconFile":"document","UTTypeConformsTo":["public.movie"],"UTTypeTagSpecification":{"public.filename-extension":["vob"],"public.mime-type":["video/dvd"]}},
		{"UTTypeIdentifier":"local.dotfiles.divx","UTTypeDescription":"DivX Video","UTTypeIconFile":"document","UTTypeConformsTo":["public.movie"],"UTTypeTagSpecification":{"public.filename-extension":["divx"],"public.mime-type":["video/divx"]}}
	]'
	mpv_bin="$("$BREW_BIN" --prefix)/bin/mpv"
	mkdir -p "$HOME/Applications"
	osacompile -o "$app" <<APPLESCRIPT
on run
    do shell script "$mpv_bin --player-operation-mode=pseudo-gui </dev/null >/dev/null 2>&1 &"
end run

on open selectedFiles
    set args to ""
    repeat with f in selectedFiles
        set args to args & " " & quoted form of POSIX path of f
    end repeat
    do shell script "$mpv_bin --player-operation-mode=pseudo-gui --" & args & " </dev/null >/dev/null 2>&1 &"
end open
APPLESCRIPT
	cp "$DOTFILES_DIR/assets/mpv-document.icns" "$app/Contents/Resources/document.icns"
	document_types="$(jq -n --argjson extensions "$extensions" --argjson utis "$utis" '[{CFBundleTypeName: "Video", CFBundleTypeRole: "Viewer", LSHandlerRank: "Default", CFBundleTypeIconFile: "document", CFBundleTypeExtensions: $extensions, LSItemContentTypes: $utis}]')"
	/usr/bin/plutil -replace CFBundleIdentifier -string local.dotfiles.mpv "$app/Contents/Info.plist"
	/usr/bin/plutil -replace CFBundleDocumentTypes -json "$document_types" "$app/Contents/Info.plist"
	/usr/bin/plutil -replace UTImportedTypeDeclarations -json "$imported" "$app/Contents/Info.plist"
	/usr/bin/codesign --force --deep --sign - "$app"
	"$lsregister" -f "$app"
	mkdir -p "${plist%/*}"
	if ! /usr/libexec/PlistBuddy -c 'Print :LSHandlers' "$plist" >/dev/null 2>&1; then
		/usr/libexec/PlistBuddy -c 'Add :LSHandlers array' "$plist"
	fi
	handlers="$(/usr/bin/plutil -extract LSHandlers json -o - "$plist" | jq --arg app local.dotfiles.mpv --argjson utis "$utis" --argjson now "$(( $(date +%s) - 978307200 ))" 'map(select(.LSHandlerContentType as $t | ($utis | index($t)) | not)) + [$utis[] | {LSHandlerContentType: ., LSHandlerRoleAll: $app, LSHandlerPreferredVersions: {LSHandlerRoleAll: "-"}, LSHandlerModificationDate: $now}]')"
	killall -u "$(id -un)" lsd 2>/dev/null || true
	sleep 1
	/usr/bin/plutil -replace LSHandlers -json "$handlers" "$plist"
	killall -u "$(id -un)" lsd 2>/dev/null || true
}

if [[ "$GUI_SETUP" == true ]]; then
	echo "${BLUE}Installing CaskaydiaCove Nerd Font${RESTORE}"
	install_nerd_font
	if [[ $SYSTEM_TYPE == "MacOS" ]]; then
		echo "${BLUE}Installing mpv wrapper and default videos${RESTORE}"
		install_mpv_defaults
	fi
fi

if [[ "$DUFS_SETUP" == true ]]; then
	echo "${BLUE}Configuring dufs file server on port ${DUFS_PORT}${RESTORE}"
	if [[ $SYSTEM_TYPE == "MacOS" ]]; then
		install_dufs_service || optional_failed=true
	else
		install_dufs_service_linux || optional_failed=true
	fi
fi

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
