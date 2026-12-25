#!/usr/bin/env bash
# shellcheck disable=SC2034

DOTFILES_MISE_MIN_VERSION="2026.12.0"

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

dotfiles_version_ge() {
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

dotfiles_canonicalize_path() {
	local path="${1:-}"
	local base parent resolved
	[[ -n "$path" ]] || return 1
	if [[ -e "$path" || -L "$path" ]]; then
		dotfiles_resolve_path "$path"
		return
	fi
	base="${path##*/}"
	parent="${path%/*}"
	[[ -n "$parent" ]] || parent="/"
	[[ "$parent" != "$path" ]] || return 1
	resolved="$(dotfiles_resolve_path "$parent" 2>/dev/null)" || return 1
	if [[ "$resolved" == "/" ]]; then
		printf '/%s\n' "$base"
	else
		printf '%s/%s\n' "$resolved" "$base"
	fi
}

dotfiles_canonical_target() {
	local path="${1:-}"
	local base parent resolved
	[[ -n "$path" ]] || return 1
	base="${path##*/}"
	parent="${path%/*}"
	[[ -n "$parent" ]] || parent="/"
	resolved="$(dotfiles_resolve_path "$parent" 2>/dev/null)" || {
		printf '%s\n' "$path"
		return 0
	}
	if [[ "$resolved" == "/" ]]; then
		printf '/%s\n' "$base"
	else
		printf '%s/%s\n' "$resolved" "$base"
	fi
}

dotfiles_path_is_within() {
	local child="$1"
	local parent="$2"
	[[ -n "$child" && -n "$parent" ]] || return 1
	[[ "$child" == "$parent" || "$child" == "$parent"/* ]]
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
	local config_dir data_dir
	: "${HOME:?HOME must be set}"
	DOTFILES_HOME="$HOME"
	DOTFILES_REPO_DIR="$repo_dir"
	DOTFILES_TRACKED_CONFIG="$repo_dir/.config/mise/conf.d/00-dotfiles.toml"

	xdg_config_home="$(dotfiles_normalize_abs "${XDG_CONFIG_HOME:-}" "$HOME/.config")"
	xdg_data_home="$(dotfiles_normalize_abs "${XDG_DATA_HOME:-}" "$HOME/.local/share")"
	xdg_cache_home="$(dotfiles_normalize_abs "${XDG_CACHE_HOME:-}" "$HOME/.cache")"
	xdg_state_home="$(dotfiles_normalize_abs "${XDG_STATE_HOME:-}" "$HOME/.local/state")"
	export XDG_CONFIG_HOME="$xdg_config_home"
	export XDG_DATA_HOME="$xdg_data_home"
	export XDG_CACHE_HOME="$xdg_cache_home"
	export XDG_STATE_HOME="$xdg_state_home"
	DOTFILES_XDG_CONFIG_HOME="$xdg_config_home"
	DOTFILES_XDG_DATA_HOME="$xdg_data_home"
	DOTFILES_XDG_CACHE_HOME="$xdg_cache_home"
	DOTFILES_XDG_STATE_HOME="$xdg_state_home"

	if [[ -n "${MISE_CONFIG_DIR:-}" ]]; then
		config_dir="$(dotfiles_normalize_abs "$MISE_CONFIG_DIR" "$xdg_config_home/mise")"
		export MISE_CONFIG_DIR="$config_dir"
	else
		config_dir="$xdg_config_home/mise"
	fi
	if [[ -n "${MISE_DATA_DIR:-}" ]]; then
		data_dir="$(dotfiles_normalize_abs "$MISE_DATA_DIR" "$xdg_data_home/mise")"
		export MISE_DATA_DIR="$data_dir"
	else
		data_dir="$xdg_data_home/mise"
	fi
	DOTFILES_MISE_CONFIG_DIR="$config_dir"
	DOTFILES_MISE_CONFIG_FILE="$config_dir/conf.d/00-dotfiles.toml"
	DOTFILES_MISE_DATA_DIR="$data_dir"
	DOTFILES_STATE_DIR="$xdg_state_home/dotfiles"
	DOTFILES_PROFILE_FILE="$DOTFILES_STATE_DIR/profile"
	DOTFILES_MANAGED_MANIFEST="$DOTFILES_STATE_DIR/managed-links.tsv"
}

dotfiles_find_mise_candidate() {
	local candidate="${DOTFILES_MISE_BIN:-}"
	if [[ -n "$candidate" ]]; then
		if [[ -x "$candidate" ]]; then
			printf '%s\n' "$candidate"
			return 0
		fi
		return 1
	fi
	candidate="$(command -v mise 2>/dev/null || true)"
	if [[ -n "$candidate" && -x "$candidate" ]]; then
		printf '%s\n' "$candidate"
		return 0
	fi
	for candidate in \
		/opt/homebrew/bin/mise \
		/usr/local/bin/mise \
		/home/linuxbrew/.linuxbrew/bin/mise \
		/usr/bin/mise \
		"$HOME/.local/bin/mise" \
		"$HOME/.cargo/bin/mise"; do
		if [[ -x "$candidate" ]]; then
			printf '%s\n' "$candidate"
			return 0
		fi
	done
	return 1
}

dotfiles_validate_mise() {
	local candidate="$1"
	local output version help_output
	[[ -x "$candidate" ]] || return 1
	output="$("$candidate" --version 2>/dev/null || true)"
	version="${output%% *}"
	version="${version#v}"
	DOTFILES_MISE_VERSION="${version:-unknown}"
	[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
	dotfiles_version_ge "$version" "$DOTFILES_MISE_MIN_VERSION" || return 1
	help_output="$("$candidate" upgrade --help 2>/dev/null || true)"
	case "$help_output" in
		*--global*) ;;
		*) return 1 ;;
	esac
	case "$help_output" in
		*--dry-run*) ;;
		*) return 1 ;;
	esac
	return 0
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

dotfiles_mise_active_entries_tsv() {
	local target="$1"
	local source="$2"
	local canonical="$3"
	jq -r --arg target "$target" --arg source "$source" --arg canonical "$canonical" '
		to_entries[]
		| .key as $key
		| .value[]?
		| select(.installed? == true)
		| select(if has("active") then .active == true else true end)
		| select((.source.path? // "") == $target or (.source.path? // "") == $source or (.source.path? // "") == $canonical)
		| [$key, (.version // ""), (.install_path // "")] | @tsv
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

dotfiles_mise_expected_commands_tsv() {
	local mise_bin="$1"
	local scratch="$2"
	local tools="$3"
	local registry_json
	registry_json="$("$mise_bin" -C "$scratch" registry --json)" || return $?
	printf '%s\n' "$registry_json" | jq -r --arg tools "$tools" '
		($tools | split("\n") | map(select(length > 0))) as $wanted
		| $wanted[] as $tool
		| ([.[] | select((.backends // []) | index($tool))][0] // null) as $entry
		| [$tool, (($entry.bins // [])[0] // "")] | @tsv
	'
}

dotfiles_command_for_tool() {
	local tool="$1"
	local commands="$2"
	local key command
	while IFS=$'\t' read -r key command; do
		[[ -n "$key" ]] || continue
		if [[ "$key" == "$tool" ]]; then
			printf '%s\n' "$command"
			return 0
		fi
	done <<< "$commands"
	return 1
}
