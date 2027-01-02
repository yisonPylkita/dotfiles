#!/usr/bin/env bash
# shellcheck disable=SC2034

dotfiles_init_env() {
	local repo_dir="$1"
	: "${HOME:?HOME must be set}"
	DOTFILES_TRACKED_CONFIG="$repo_dir/.config/mise/conf.d/00-dotfiles.toml"
	DOTFILES_DUFS_TRACKED_CONFIG="$repo_dir/.config/mise/conf.d/10-dotfiles-dufs.toml"
	export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
	export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
	export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
	export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
	if [[ -n "${MISE_CONFIG_DIR:-}" ]]; then
		export MISE_CONFIG_DIR
	else
		MISE_CONFIG_DIR="$XDG_CONFIG_HOME/mise"
	fi
	if [[ -n "${MISE_DATA_DIR:-}" ]]; then
		export MISE_DATA_DIR
	fi
	DOTFILES_MISE_CONFIG_FILE="$MISE_CONFIG_DIR/conf.d/00-dotfiles.toml"
	DOTFILES_DUFS_MISE_CONFIG_FILE="$MISE_CONFIG_DIR/conf.d/10-dotfiles-dufs.toml"
	DOTFILES_TRACKED_CONFIG_FILES=("$DOTFILES_TRACKED_CONFIG")
	DOTFILES_MISE_CONFIG_FILES=("$DOTFILES_MISE_CONFIG_FILE")
}

dotfiles_prepare_cli_environment() {
	local action="$1"
	local mise
	if ! command -v python3 >/dev/null 2>&1; then
		printf 'Error: python3 is required to %s Mise-managed CLI tools.\n' "$action" >&2
		return 1
	fi
	if [[ ! -f "$DOTFILES_TRACKED_CONFIG" ]]; then
		printf 'Error: tracked Mise configuration is missing: %s\n' "$DOTFILES_TRACKED_CONFIG" >&2
		return 1
	fi
	if [[ ! -L "$DOTFILES_MISE_CONFIG_FILE" || ! "$DOTFILES_MISE_CONFIG_FILE" -ef "$DOTFILES_TRACKED_CONFIG" ]]; then
		printf 'Error: Mise global config fragment must be a symlink to the tracked configuration: %s (expected %s). Run setup-config.sh first.\n' "$DOTFILES_MISE_CONFIG_FILE" "$DOTFILES_TRACKED_CONFIG" >&2
		return 1
	fi
	if [[ -e "$DOTFILES_DUFS_MISE_CONFIG_FILE" || -L "$DOTFILES_DUFS_MISE_CONFIG_FILE" ]]; then
		if [[ ! -L "$DOTFILES_DUFS_MISE_CONFIG_FILE" || ! "$DOTFILES_DUFS_MISE_CONFIG_FILE" -ef "$DOTFILES_DUFS_TRACKED_CONFIG" ]]; then
			printf 'Error: Mise global config fragment must be a symlink to the tracked configuration: %s (expected %s). Run setup-config.sh --dufs first.\n' "$DOTFILES_DUFS_MISE_CONFIG_FILE" "$DOTFILES_DUFS_TRACKED_CONFIG" >&2
			return 1
		fi
		DOTFILES_TRACKED_CONFIG_FILES+=("$DOTFILES_DUFS_TRACKED_CONFIG")
		DOTFILES_MISE_CONFIG_FILES+=("$DOTFILES_DUFS_MISE_CONFIG_FILE")
	fi
	if [[ -n "${DOTFILES_MISE_BIN:-}" ]]; then
		if [[ ! -x "$DOTFILES_MISE_BIN" ]]; then
			printf 'Error: DOTFILES_MISE_BIN is not executable: %s\n' "$DOTFILES_MISE_BIN" >&2
			return 1
		fi
		mise="$DOTFILES_MISE_BIN"
	else
		mise="$(command -v mise 2>/dev/null || true)"
		if [[ -z "$mise" || ! -x "$mise" ]]; then
			printf 'Error: mise is not installed or not found on PATH. Run bash ~/dotfiles/new.bash or install Mise first.\n' >&2
			return 1
		fi
	fi
	DOTFILES_MISE_SELECTED_BIN="$mise"
}

dotfiles_mise_declared_tools() {
	local mise_bin="$1"
	local scratch="$2"
	local json
	json="$("$mise_bin" -C "$scratch" config ls --json)" || return $?
	printf '%s\n' "$json" | python3 -c '
import json
import sys

paths = set(sys.argv[1:])
tools = set()
for entry in json.load(sys.stdin):
    if entry.get("path") in paths:
        tools.update(entry.get("tools", []))
for tool in sorted(tools):
    print(tool)
' "${DOTFILES_MISE_CONFIG_FILES[@]}" "${DOTFILES_TRACKED_CONFIG_FILES[@]}"
}

dotfiles_mise_managed_keys() {
	python3 -c '
import json
import sys

paths = set(sys.argv[1:])
data = json.load(sys.stdin)
for key, values in data.items():
    if not isinstance(values, list):
        continue
    for item in values:
        if not isinstance(item, dict) or item.get("installed") is not True:
            continue
        if "active" in item and item.get("active") is not True:
            continue
        entry_source = item.get("source")
        path = entry_source.get("path") if isinstance(entry_source, dict) else None
        if isinstance(path, str) and path in paths:
            print(key)
            break
' "${DOTFILES_MISE_CONFIG_FILES[@]}" "${DOTFILES_TRACKED_CONFIG_FILES[@]}"
}
