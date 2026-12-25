#!/usr/bin/env bash
# shellcheck disable=SC2034

dotfiles_init_env() {
	local repo_dir="$1"
	: "${HOME:?HOME must be set}"
	DOTFILES_TRACKED_CONFIG="$repo_dir/.config/mise/conf.d/00-dotfiles.toml"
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
}

dotfiles_prepare_cli_environment() {
	local action="$1"
	local mise
	if ! command -v jq >/dev/null 2>&1; then
		printf 'Error: jq is required to %s Mise-managed CLI tools.\n' "$action" >&2
		return 1
	fi
	if [[ ! -f "$DOTFILES_TRACKED_CONFIG" ]]; then
		printf 'Error: tracked Mise configuration is missing: %s\n' "$DOTFILES_TRACKED_CONFIG" >&2
		return 1
	fi
	if [[ ! -L "$DOTFILES_MISE_CONFIG_FILE" || ! -f "$DOTFILES_TRACKED_CONFIG" || ! "$DOTFILES_MISE_CONFIG_FILE" -ef "$DOTFILES_TRACKED_CONFIG" ]]; then
		printf 'Error: Mise global config fragment must be a symlink to the tracked configuration: %s (expected %s). Run setup-config.sh --gui first.\n' "$DOTFILES_MISE_CONFIG_FILE" "$DOTFILES_TRACKED_CONFIG" >&2
		return 1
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
			printf 'Error: mise is not installed or not found on PATH. Run setup --gui on a full profile or install Mise first.\n' >&2
			return 1
		fi
	fi
	DOTFILES_MISE_SELECTED_BIN="$mise"
}

dotfiles_mise_declared_tools() {
	local mise_bin="$1"
	local scratch="$2"
	local target="$3"
	local source="$4"
	local json
	json="$("$mise_bin" -C "$scratch" config ls --json)" || return $?
	printf '%s\n' "$json" | jq -r --arg target "$target" --arg source "$source" '
		.[]
		| select(.path == $target or .path == $source)
		| .tools[]
	' | sort -u
}

dotfiles_mise_managed_keys() {
	local target="$1"
	local source="$2"
	jq -r --arg target "$target" --arg source "$source" '
		to_entries[]
		| select(
			[
				.value[]?
				| select(.installed? == true)
				| select(if has("active") then .active == true else true end)
				| select((.source.path? // "") == $target or (.source.path? // "") == $source)
			] | length > 0
		)
		| .key
	'
}
