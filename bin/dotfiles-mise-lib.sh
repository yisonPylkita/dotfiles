#!/usr/bin/env bash
# shellcheck disable=SC2034

dotfiles_normalize_abs() {
	local value="${1:-}"
	local fallback="$2"
	if [[ -n "$value" && "$value" == /* ]]; then
		while [[ "$value" == */ && "$value" != "/" ]]; do
			value="${value%/}"
		done
		printf '%s\n' "$value"
	else
		printf '%s\n' "$fallback"
	fi
}

dotfiles_resolve_path() {
	local path="${1:-}"
	local target directory
	local hops=0
	[[ -n "$path" ]] || return 1
	while [[ -L "$path" ]]; do
		hops=$((hops + 1))
		((hops <= 40)) || return 1
		target="$(readlink "$path")" || return 1
		case "$target" in
			/*) path="$target" ;;
			*) path="$(dirname "$path")/$target" ;;
		esac
	done
	if [[ -d "$path" ]]; then
		(cd -P "$path" && pwd -P)
		return
	fi
	if [[ -e "$path" ]]; then
		directory="$(cd -P "$(dirname "$path")" && pwd -P)" || return 1
		if [[ "$directory" == "/" ]]; then
			printf '/%s\n' "${path##*/}"
		else
			printf '%s/%s\n' "$directory" "${path##*/}"
		fi
		return 0
	fi
	return 1
}

dotfiles_canonical_target() {
	local path="${1:-}"
	local base parent resolved
	[[ -n "$path" ]] || return 1
	base="${path##*/}"
	parent="${path%/*}"
	[[ -n "$parent" ]] || parent="/"
	resolved="$(dotfiles_resolve_path "$parent" 2>/dev/null || true)"
	if [[ -z "$resolved" ]]; then
		printf '%s\n' "$path"
		return 0
	fi
	if [[ "$resolved" == "/" ]]; then
		printf '/%s\n' "$base"
	else
		printf '%s/%s\n' "$resolved" "$base"
	fi
}

dotfiles_validate_owned_link() {
	local link="$1"
	local source="$2"
	local resolved_link resolved_source
	[[ -L "$link" && -f "$link" ]] || return 1
	resolved_link="$(dotfiles_resolve_path "$link" 2>/dev/null)" || return 1
	resolved_source="$(dotfiles_resolve_path "$source" 2>/dev/null)" || return 1
	[[ "$resolved_link" == "$resolved_source" ]]
}

dotfiles_init_env() {
	local repo_dir="$1"
	local xdg_config_home xdg_data_home xdg_cache_home xdg_state_home
	local config_dir
	: "${HOME:?HOME must be set}"
	DOTFILES_TRACKED_CONFIG="$repo_dir/.config/mise/conf.d/00-dotfiles.toml"

	xdg_config_home="$(dotfiles_normalize_abs "${XDG_CONFIG_HOME:-}" "$HOME/.config")"
	xdg_data_home="$(dotfiles_normalize_abs "${XDG_DATA_HOME:-}" "$HOME/.local/share")"
	xdg_cache_home="$(dotfiles_normalize_abs "${XDG_CACHE_HOME:-}" "$HOME/.cache")"
	xdg_state_home="$(dotfiles_normalize_abs "${XDG_STATE_HOME:-}" "$HOME/.local/state")"
	export XDG_CONFIG_HOME="$xdg_config_home"
	export XDG_DATA_HOME="$xdg_data_home"
	export XDG_CACHE_HOME="$xdg_cache_home"
	export XDG_STATE_HOME="$xdg_state_home"

	if [[ -n "${MISE_CONFIG_DIR:-}" ]]; then
		config_dir="$(dotfiles_normalize_abs "$MISE_CONFIG_DIR" "$xdg_config_home/mise")"
		export MISE_CONFIG_DIR="$config_dir"
	else
		config_dir="$xdg_config_home/mise"
	fi
	if [[ -n "${MISE_DATA_DIR:-}" ]]; then
		MISE_DATA_DIR="$(dotfiles_normalize_abs "$MISE_DATA_DIR" "$xdg_data_home/mise")"
		export MISE_DATA_DIR
	fi
	DOTFILES_MISE_CONFIG_FILE="$config_dir/conf.d/00-dotfiles.toml"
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
	if [[ ! -e "$DOTFILES_MISE_CONFIG_FILE" ]]; then
		printf 'Error: Mise global config fragment is missing: %s. Run setup-config.sh --gui first.\n' "$DOTFILES_MISE_CONFIG_FILE" >&2
		return 1
	fi
	if ! dotfiles_validate_owned_link "$DOTFILES_MISE_CONFIG_FILE" "$DOTFILES_TRACKED_CONFIG"; then
		printf 'Error: Mise global config fragment is not owned by this dotfiles checkout: %s (expected symlink to %s). Run setup-config.sh --gui to repair it.\n' \
			"$DOTFILES_MISE_CONFIG_FILE" "$DOTFILES_TRACKED_CONFIG" >&2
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

dotfiles_key_token() {
	local key="${1##*:}"
	printf '%s\n' "${key##*/}"
}

dotfiles_mise_declared_tools() {
	local mise_bin="$1"
	local scratch="$2"
	local target="$3"
	local source="$4"
	local canonical="$5"
	local json
	json="$("$mise_bin" -C "$scratch" config ls --json)" || return $?
	printf '%s\n' "$json" | jq -r --arg target "$target" --arg source "$source" --arg canonical "$canonical" '
		.[]
		| select(.path == $target or .path == $source or .path == $canonical)
		| .tools[]
	' | sort -u
}

dotfiles_mise_entries_tsv() {
	local target="$1"
	local source="$2"
	local canonical="$3"
	jq -r --arg target "$target" --arg source "$source" --arg canonical "$canonical" '
		to_entries[]
		| .key as $key
		| (([.value[]? | .source.path? // ""] | unique)) as $paths
		| [
				(if ([.value[]? | .source.path? // ""] | any(.[]; . == $target or . == $source or . == $canonical)) then "managed" else "other" end),
				$key,
				($paths | join(";"))
			] | @tsv
	'
}

dotfiles_mise_managed_keys() {
	local target="$1"
	local source="$2"
	local canonical="$3"
	jq -r --arg target "$target" --arg source "$source" --arg canonical "$canonical" '
		to_entries[]
		| select(
			[
				.value[]?
				| select(.installed? == true)
				| select(if has("active") then .active == true else true end)
				| select((.source.path? // "") == $target or (.source.path? // "") == $source or (.source.path? // "") == $canonical)
			] | length > 0
		)
		| .key
	'
}
