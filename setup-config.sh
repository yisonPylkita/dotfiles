#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
full_setup=false
rollback_mode=false
while (( $# > 0 )); do
	case "$1" in
		--gui)
			full_setup=true
			shift
			;;
		--rollback)
			rollback_mode=true
			shift
			;;
		--help|-h)
			printf 'Usage: setup-config.sh [--gui|--rollback]\n'
			printf '  --gui          Include editor, AI, browser, and GUI configuration.\n'
			printf '  --rollback     Remove managed links and restore verified backups.\n'
			exit 0
			;;
		*)
			printf 'Unknown option: %s\n' "$1" >&2
			exit 64
			;;
	esac
done
if [[ "$full_setup" == true && "$rollback_mode" == true ]]; then
	printf 'Error: --gui and --rollback cannot be combined.\n' >&2
	exit 64
fi

home_dir="$(cd -P "$HOME" && pwd -P)"
config_home="${XDG_CONFIG_HOME:-$home_dir/.config}"
state_home="${XDG_STATE_HOME:-$home_dir/.local/state}"
zsh_dir="${ZDOTDIR:-$home_dir}"
mise_config_dir="${MISE_CONFIG_DIR:-$config_home/mise}"

if [[ "$config_home" != /* ]]; then
	config_home="$home_dir/.config"
fi
if [[ "$state_home" != /* ]]; then
	state_home="$home_dir/.local/state"
fi
if [[ "$zsh_dir" != /* ]]; then
	zsh_dir="$(pwd -P)/$zsh_dir"
fi
if [[ "$mise_config_dir" != /* ]]; then
	mise_config_dir="$config_home/mise"
fi

reject_parent_components() {
	case "$1" in
		*"/../"*|*"/..")
			printf 'Error: paths containing .. are not supported: %s\n' "$1" >&2
			return 1
			;;
	esac
}

reject_parent_components "$config_home"
reject_parent_components "$state_home"
reject_parent_components "$zsh_dir"
reject_parent_components "$mise_config_dir"

link_sources=()
link_targets=()
seed_sources=()
seed_targets=()
empty_targets=()

add_link() {
	link_sources+=("$1")
	link_targets+=("$2")
}

add_seed() {
	seed_sources+=("$1")
	seed_targets+=("$2")
}

add_empty() {
	empty_targets+=("$1")
}

add_link "$repo_dir/.zshrc" "$zsh_dir/.zshrc"
add_link "$repo_dir/.zshenv" "$zsh_dir/.zshenv"
add_link "$repo_dir/.zprofile" "$zsh_dir/.zprofile"
add_empty "$home_dir/.zsh_local"
add_empty "$home_dir/.zshenv_local"
add_empty "$home_dir/.config/dotfiles/setup.local.bash"

if [[ "$full_setup" == true || "$rollback_mode" == true ]]; then
	add_link "$repo_dir/bin/dotfiles-cli-install" "$home_dir/.local/bin/dotfiles-cli-install"
	add_link "$repo_dir/bin/dotfiles-cli-update" "$home_dir/.local/bin/dotfiles-cli-update"
	add_link "$repo_dir/bin/dotfiles-rustup-update" "$home_dir/.local/bin/dotfiles-rustup-update"
	add_link "$repo_dir/bin/dotfiles-rust-update" "$home_dir/.local/bin/dotfiles-rust-update"
	add_link "$repo_dir/bin/dotfiles-ai-build" "$home_dir/.local/bin/dotfiles-ai-build"
	add_link "$repo_dir/bin/rustup-report" "$home_dir/.local/bin/rustup-report"
	add_link "$repo_dir/bin/zellij-fork" "$home_dir/.local/bin/zellij-fork"
	add_link "$repo_dir/.config/mise/conf.d/00-dotfiles.toml" "$mise_config_dir/conf.d/00-dotfiles.toml"
	add_link "$repo_dir/.config/zellij/config.kdl" "$config_home/zellij/config.kdl"
	add_link "$repo_dir/nvim/init.vim" "$config_home/nvim/init.vim"
	add_link "$repo_dir/nvim/init.vim" "$home_dir/.vimrc"
	add_link "$repo_dir/.config/ghostty/config.ghostty" "$config_home/ghostty/config.ghostty"
	add_link "$repo_dir/opencode/commands/web-debug.md" "$config_home/opencode/commands/web-debug.md"
	add_link "$repo_dir/opencode/plugins/deepseek-pricing/index.ts" "$config_home/opencode/plugins/deepseek-pricing/index.ts"
	add_link "$repo_dir/opencode/plugins/deepseek-pricing/schedule.mjs" "$config_home/opencode/plugins/deepseek-pricing/schedule.mjs"
	add_link "$repo_dir/opencode/plugins/deepseek-pricing/tui.tsx" "$config_home/opencode/plugins/deepseek-pricing/tui.tsx"
	add_link "$repo_dir/ai/skills/system-audit/SKILL.md" "$config_home/opencode/skills/system-audit/SKILL.md"
	add_link "$repo_dir/ai/skills/system-audit/SKILL.md" "$home_dir/.claude/skills/system-audit/SKILL.md"
	add_link "$repo_dir/ai/skills/system-audit/SKILL.md" "$home_dir/.agents/skills/system-audit/SKILL.md"
	add_seed "$repo_dir/.config/cd4a/config.json" "$config_home/cd4a/config.json"
fi

canonicalize_target() {
	local target="$1"
	local parent="${target%/*}"
	local name="${target##*/}"
	local probe="$parent"
	local suffix=''
	local component
	local resolved_parent

	while [[ ! -d "$probe" ]]; do
		if [[ -e "$probe" || -L "$probe" ]]; then
			printf 'Error: destination parent is not a directory: %s\n' "$probe" >&2
			return 1
		fi
		if [[ "$probe" == "/" ]]; then
			printf 'Error: cannot resolve destination: %s\n' "$target" >&2
			return 1
		fi
		component="${probe##*/}"
		suffix="/$component$suffix"
		probe="${probe%/*}"
		[[ -n "$probe" ]] || probe="/"
	done

	resolved_parent="$(cd -P "$probe" && pwd -P)"
	if [[ "$resolved_parent" == "/" ]]; then
		resolved_parent="/${suffix#/}"
	else
		resolved_parent="$resolved_parent$suffix"
	fi
	[[ "$resolved_parent" == "/" ]] || resolved_parent="${resolved_parent%/}"
	case "$resolved_parent" in
		"$repo_dir"|"$repo_dir"/*)
			printf 'Error: destination directory resolves inside the checkout: %s\n' "$target" >&2
			return 1
			;;
	esac
	if [[ "$resolved_parent" == "/" ]]; then
		NORMALIZED_TARGET="/$name"
	else
		NORMALIZED_TARGET="$resolved_parent/$name"
	fi
}

canonicalize_target "$state_home/dotfiles/managed-links.tsv"
managed_manifest="$NORMALIZED_TARGET"
state_dir="${managed_manifest%/*}"
operation_dir="$state_dir/rollback-operation"
canonicalize_target "$state_home/dotfiles/profile"
profile_file="$NORMALIZED_TARGET"
operation_exists=false
operation_modified=false
operation_created=false
op_actions=()
op_targets=()
op_sources=()
op_backups=()
op_modes=()
op_digests=()
previous_links=()
if [[ -f "$managed_manifest" ]]; then
	while IFS= read -r previous_link; do
		[[ -n "$previous_link" ]] && previous_links+=("$previous_link")
	done < "$managed_manifest"
fi

ai_generated_file=''
if [[ "$full_setup" == true || "$rollback_mode" == true ]]; then
	ai_generated_file="$config_home/ai/AGENTS.md"
	canonicalize_target "$ai_generated_file"
	ai_generated_file="$NORMALIZED_TARGET"
	if [[ "$full_setup" == true ]] && { [[ ! -f "$repo_dir/ai/AGENTS.md" ]] || [[ ! -x "$repo_dir/bin/dotfiles-ai-build" ]]; }; then
		printf 'Error: AI instruction sources are missing from %s\n' "$repo_dir" >&2
		exit 1
	fi
	if [[ -d "$ai_generated_file" ]]; then
		printf 'Error: refusing to replace directory: %s\n' "$ai_generated_file" >&2
		exit 1
	fi
	add_link "$ai_generated_file" "$home_dir/.claude/CLAUDE.md"
	add_link "$ai_generated_file" "$config_home/opencode/AGENTS.md"
fi

canonical_link_targets=()
canonical_seed_targets=()
canonical_empty_targets=()
all_targets=()

for ((i = 0; i < ${#link_sources[@]}; i++)); do
	source="${link_sources[$i]}"
	target="${link_targets[$i]}"
	if [[ "$rollback_mode" != true ]] && [[ "$source" != "$ai_generated_file" ]] && [[ ! -f "$source" || -L "$source" ]]; then
		printf 'Error: missing regular repository file: %s\n' "$source" >&2
		exit 1
	fi
	canonicalize_target "$target"
	canonical_target="$NORMALIZED_TARGET"
	if [[ "$canonical_target" == "$source" ]]; then
		printf 'Error: source and destination are the same path: %s\n' "$source" >&2
		exit 1
	fi
	if [[ -d "$canonical_target" ]]; then
		printf 'Error: refusing to replace directory: %s\n' "$canonical_target" >&2
		exit 1
	fi
	if [[ "$full_setup" == true && "$source" == "$repo_dir/.config/mise/conf.d/00-dotfiles.toml" ]]; then
		if [[ -e "$canonical_target" || -L "$canonical_target" ]]; then
			if [[ ! -L "$canonical_target" || "$(readlink "$canonical_target" 2>/dev/null || true)" != "$source" ]]; then
				printf 'Error: refusing to replace unrelated existing Mise fragment: %s\n' "$canonical_target" >&2
				exit 1
			fi
		fi
	fi
	canonical_link_targets+=("$canonical_target")
	all_targets+=("$canonical_target")
done

rollback_expected_source() {
	local wanted="$1"
	local index
	for ((index = 0; index < ${#canonical_link_targets[@]}; index++)); do
		if [[ "${canonical_link_targets[$index]}" == "$wanted" ]]; then
			printf '%s\n' "${link_sources[$index]}"
			return 0
		fi
	done
	return 1
}

rollback_owned_obsolete_link() {
	local current="$1"
	case "$current" in
		"$repo_dir"/*)
			[[ ! -e "$current" ]] && return 0
			;;
	esac
	return 1
}

read_mode() {
	local mode
	if mode="$(stat -f '%Lp' "$1" 2>/dev/null)" && [[ "$mode" =~ ^[0-7]+$ ]]; then
		printf '%s\n' "$mode"
	else
		stat -c '%a' "$1"
	fi
}

sha256_hex_valid() {
	[[ "$1" =~ ^[0-9a-fA-F]{64}$ ]]
}

sha256_file_value() {
	local output digest normalized
	if command -v shasum >/dev/null 2>&1; then
		if ! output="$(shasum -a 256 "$1")"; then
			return 1
		fi
	else
		if ! output="$(sha256sum "$1")"; then
			return 1
		fi
	fi
	digest="${output%%[[:space:]]*}"
	sha256_hex_valid "$digest" || return 1
	normalized="$(printf '%s' "$digest" | tr 'A-F' 'a-f')" || return 1
	printf '%s\n' "$normalized"
}

sha256_string_value() {
	local output digest normalized
	if command -v shasum >/dev/null 2>&1; then
		if ! output="$(printf '%s' "$1" | shasum -a 256)"; then
			return 1
		fi
	else
		if ! output="$(printf '%s' "$1" | sha256sum)"; then
			return 1
		fi
	fi
	digest="${output%%[[:space:]]*}"
	sha256_hex_valid "$digest" || return 1
	normalized="$(printf '%s' "$digest" | tr 'A-F' 'a-f')" || return 1
	printf '%s\n' "$normalized"
}

path_digest() {
	local path="$1"
	local target digest
	if [[ -L "$path" ]]; then
		target="$(readlink "$path")" || return 1
		if ! digest="$(sha256_string_value "$target")"; then
			return 1
		fi
		sha256_hex_valid "$digest" || return 1
		printf 'link:%s\n' "$digest"
	elif [[ -f "$path" ]]; then
		if ! digest="$(sha256_file_value "$path")"; then
			return 1
		fi
		sha256_hex_valid "$digest" || return 1
		printf 'file:%s\n' "$digest"
	else
		return 1
	fi
}

operation_digest_valid() {
	local digest="$1"
	local hex
	case "$digest" in
		file:*) hex="${digest#file:}" ;;
		link:*) hex="${digest#link:}" ;;
		*) return 1 ;;
	esac
	sha256_hex_valid "$hex"
}

operation_digest_matches() {
	local recorded="$1"
	local computed="$2"
	local recorded_hex computed_hex
	[[ "$recorded" == *:* && "$computed" == *:* ]] || return 1
	[[ "${recorded%%:*}" == "${computed%%:*}" ]] || return 1
	recorded_hex="$(printf '%s' "${recorded#*:}" | tr 'A-F' 'a-f')" || return 1
	computed_hex="$(printf '%s' "${computed#*:}" | tr 'A-F' 'a-f')" || return 1
	[[ "${#recorded_hex}" -eq 64 && "${#computed_hex}" -eq 64 && "$recorded_hex" == "$computed_hex" ]]
}

operation_file_has_final_newline() {
	local file="$1"
	local trailing
	if [[ ! -f "$file" || -L "$file" ]]; then
		return 1
	fi
	if [[ ! -s "$file" ]]; then
		return 0
	fi
	if ! trailing="$(tail -c 1 "$file" 2>/dev/null | wc -l | tr -d '[:space:]')"; then
		return 1
	fi
	[[ "$trailing" == "1" ]]
}

operation_links_file_shape_valid() {
	local file="$1"
	local action target source backup mode digest extra
	if ! operation_file_has_final_newline "$file"; then
		return 1
	fi
	while IFS=$'\t' read -r action target source backup mode digest extra; do
		[[ -n "$action" && -n "$target" && -n "$source" && -n "$backup" && -n "$mode" && -n "$digest" && -z "$extra" ]] || return 1
		case "$action" in
			create|replace) ;;
			*) return 1 ;;
		esac
		[[ "$target" == /* && "$source" == /* ]] || return 1
	done < "$file"
	return 0
}

path_has_parent_components() {
	case "$1" in
		*"/../"*|*"/.."|*"/./"*|*"/."|"."|"./") return 0 ;;
	esac
	return 1
}

restore_previous_state_file() {
	local destination="$1"
	local snapshot="$2"
	local present="$3"
	local temp_file mode
	if [[ "$present" == present ]]; then
		[[ -f "$snapshot" && ! -L "$snapshot" ]] || return 1
		temp_file="$(mktemp "${destination}.restore.XXXXXX")" || return 1
		if ! cp "$snapshot" "$temp_file"; then
			rm -f "$temp_file"
			return 1
		fi
		mode="$(read_mode "$snapshot" 2>/dev/null || true)"
		if [[ -n "$mode" ]] && ! chmod "$mode" "$temp_file"; then
			rm -f "$temp_file"
			return 1
		fi
		if ! mv -f "$temp_file" "$destination"; then
			rm -f "$temp_file"
			return 1
		fi
		return 0
	fi
	if [[ -e "$destination" || -L "$destination" ]]; then
		rm -f "$destination" || return 1
	fi
	return 0
}

perform_rollback() {
	local failed=false
	local operation_manifest="$operation_dir/links.tsv"
	local operation_state="$operation_dir/previous-state.tsv"
	local previous_manifest_snapshot="$operation_dir/previous-managed-links.tsv"
	local previous_profile_snapshot="$operation_dir/previous-profile"
	local previous_manifest_present=unknown
	local previous_profile_present=unknown
	local state_key state_value state_extra
	local action target source backup mode digest extra
	local expected_source canonical_target target_parent target_suffix
	local backup_dir expected_suffix backup_digest
	local current target_digest actual_mode
	local seen_targets=$'\n'
	if [[ ! -e "$operation_dir" && ! -L "$operation_dir" ]]; then
		printf 'No recorded dotfiles rollback operation found; leaving links and backups untouched.\n'
		if [[ -e "$managed_manifest" || -L "$managed_manifest" || -e "$profile_file" || -L "$profile_file" ]]; then
			printf 'Existing manifest/profile state was left untouched; rollback only reverses changes recorded by setup. Restore historical links manually if needed.\n' >&2
		fi
		return 0
	fi
	if [[ ! -d "$operation_dir" || -L "$operation_dir" || ! -f "$operation_manifest" || -L "$operation_manifest" || ! -f "$operation_state" || -L "$operation_state" ]]; then
		printf 'Error: rollback operation state is incomplete or invalid at %s; leaving all links and backups untouched. Review the state manually before retrying.\n' "$operation_dir" >&2
		return 1
	fi
	if ! operation_links_file_shape_valid "$operation_manifest" || ! operation_file_has_final_newline "$operation_state"; then
		printf 'Error: rollback encountered failures: operation record is ambiguous or invalid (incomplete, unterminated, or has an invalid digest) at %s; leaving links, backups and retry state untouched.\n' "$operation_dir" >&2
		return 1
	fi
	while IFS=$'\t' read -r state_key state_value state_extra; do
		[[ -n "$state_key" ]] || continue
		if [[ -n "$state_extra" ]]; then
			printf 'Error: malformed rollback previous-state record; leaving links and backups untouched.\n' >&2
			return 1
		fi
		case "$state_key:$state_value" in
			manifest:present|manifest:absent)
				if [[ "$previous_manifest_present" != unknown ]]; then
					printf 'Error: duplicate rollback previous-state manifest record.\n' >&2
					return 1
				fi
				previous_manifest_present="$state_value"
				;;
			profile:present|profile:absent)
				if [[ "$previous_profile_present" != unknown ]]; then
					printf 'Error: duplicate rollback previous-state profile record.\n' >&2
					return 1
				fi
				previous_profile_present="$state_value"
				;;
			*)
				printf 'Error: invalid rollback previous-state record: %s\n' "$state_key" >&2
				return 1
				;;
		esac
	done < "$operation_state"
	if [[ "$previous_manifest_present" == unknown || "$previous_profile_present" == unknown ]]; then
		printf 'Error: incomplete rollback previous-state record; leaving links and backups untouched.\n' >&2
		return 1
	fi
	if [[ "$previous_manifest_present" == present && ( ! -f "$previous_manifest_snapshot" || -L "$previous_manifest_snapshot" ) ]]; then
		printf 'Error: previous manifest snapshot is missing or invalid; leaving links and backups untouched.\n' >&2
		return 1
	fi
	if [[ "$previous_profile_present" == present && ( ! -f "$previous_profile_snapshot" || -L "$previous_profile_snapshot" ) ]]; then
		printf 'Error: previous profile snapshot is missing or invalid; leaving links and backups untouched.\n' >&2
		return 1
	fi

	while IFS=$'\t' read -r action target source backup mode digest extra; do
		[[ -n "$action" ]] || continue
		if [[ -n "$extra" ]]; then
			printf 'Warning: preserving ambiguous rollback record with extra fields for target: %s\n' "$target" >&2
			failed=true
			continue
		fi
		case "$action" in
			create|replace) ;;
			*)
				printf 'Warning: preserving ambiguous rollback record with invalid action: %s\n' "$action" >&2
				failed=true
				continue
				;;
		esac
		if [[ -z "$target" || "$target" != /* || -z "$source" || "$source" != /* ]] || \
			path_has_parent_components "$target" || path_has_parent_components "$source"; then
			printf 'Warning: preserving ambiguous rollback record with invalid paths: %s %s\n' "$target" "$source" >&2
			failed=true
			continue
		fi
		if [[ "$seen_targets" == *$'\n'"$target"$'\n'* ]]; then
			printf 'Warning: preserving duplicate rollback record for target: %s\n' "$target" >&2
			failed=true
			continue
		fi
		seen_targets="${seen_targets}${target}"$'\n'
		if ! canonicalize_target "$target" >/dev/null 2>&1 || [[ "$NORMALIZED_TARGET" != "$target" ]]; then
			printf 'Warning: preserving ambiguous rollback target with unresolved parent directory: %s\n' "$target" >&2
			failed=true
			continue
		fi
		expected_source="$(rollback_expected_source "$target" || true)"
		if [[ -z "$expected_source" || "$source" != "$expected_source" ]]; then
			printf 'Warning: preserving ambiguous rollback record with unexpected source ownership: %s\n' "$target" >&2
			failed=true
			continue
		fi
		target_parent="${target%/*}"
		if [[ -z "$target_parent" || ! -d "$target_parent" || -L "$target_parent" ]]; then
			printf 'Warning: preserving ambiguous rollback target with missing or non-directory parent: %s\n' "$target" >&2
			failed=true
			continue
		fi
		if [[ "$action" == create ]]; then
			if [[ "$backup" != "-" || "$mode" != "-" || "$digest" != "-" ]]; then
				printf 'Warning: preserving ambiguous create record with backup or mode data: %s\n' "$target" >&2
				failed=true
				continue
			fi
			if [[ -L "$target" ]]; then
				current="$(readlink "$target" 2>/dev/null || true)"
				if [[ "$current" != "$source" ]]; then
					printf 'Warning: preserving non-owned symlink at created target: %s\n' "$target" >&2
					continue
				fi
				if ! rm -f "$target"; then
					printf 'Warning: failed to remove created link: %s\n' "$target" >&2
					failed=true
				fi
			elif [[ -e "$target" ]]; then
				printf 'Warning: preserving user file at created target: %s\n' "$target" >&2
			fi
			continue
		fi
		if [[ -z "$backup" || "$backup" == "-" || "$backup" != /* || -z "$digest" || "$digest" == "-" ]] || \
			path_has_parent_components "$backup"; then
			printf 'Warning: preserving ambiguous replace record with invalid backup mapping: %s\n' "$target" >&2
			failed=true
			continue
		fi
		target_suffix="${target#/}"
		expected_suffix="originals/$target_suffix"
		case "$backup" in
			*/"$expected_suffix") ;;
			*)
				printf 'Warning: preserving ambiguous backup mapping for target: %s\n' "$target" >&2
				failed=true
				continue
				;;
		esac
		backup_dir="${backup%/"$expected_suffix"}"
		if [[ "$backup" != "$backup_dir/$expected_suffix" || "${backup_dir%/*}" != "$state_dir" || "${backup_dir##*/}" != dotfiles-setup-* || -L "$backup_dir" || ! -d "$backup_dir" ]]; then
			printf 'Warning: preserving ambiguous backup directory mapping for target: %s\n' "$target" >&2
			failed=true
			continue
		fi
		backup_dir="${backup%/*}"
		if [[ -L "$backup_dir" || ! -d "$backup_dir" ]]; then
			printf 'Warning: preserving ambiguous backup parent directory for target: %s\n' "$target" >&2
			failed=true
			continue
		fi
		if ! operation_digest_valid "$digest"; then
			printf 'Warning: preserving ambiguous or malformed backup digest for target: %s\n' "$target" >&2
			failed=true
			continue
		fi
		case "$digest" in
			file:*)
				if [[ "$mode" == "-" || ! "$mode" =~ ^[0-7]+$ ]]; then
					printf 'Warning: preserving ambiguous file backup mode for target: %s\n' "$target" >&2
					failed=true
					continue
				fi
				;;
			link:*)
				if [[ "$mode" != "-" ]]; then
					printf 'Warning: preserving ambiguous symlink backup mode for target: %s\n' "$target" >&2
					failed=true
					continue
				fi
				;;
		esac
		if [[ -e "$backup" || -L "$backup" ]]; then
			if [[ -L "$backup" || -f "$backup" ]]; then
				if ! backup_digest="$(path_digest "$backup" 2>/dev/null)"; then
					printf 'Warning: failed to compute backup digest for %s; preserving link, backup and retry state.\n' "$backup" >&2
					failed=true
					continue
				fi
			else
				backup_digest=''
			fi
			if ! operation_digest_matches "$digest" "$backup_digest"; then
				printf 'Warning: preserving backup that does not match its recorded target mapping: %s\n' "$backup" >&2
				failed=true
				continue
			fi
			if [[ -L "$target" ]]; then
				current="$(readlink "$target" 2>/dev/null || true)"
				if [[ "$current" != "$source" ]]; then
					printf 'Warning: preserving foreign symlink at replaced target: %s (original backup remains at %s)\n' "$target" "$backup" >&2
					failed=true
					continue
				fi
			elif [[ -e "$target" ]]; then
				printf 'Warning: preserving user file at replaced target: %s (original backup remains at %s)\n' "$target" "$backup" >&2
				failed=true
				continue
			fi
			if [[ -f "$backup" && ! -L "$backup" && "$mode" != "-" ]]; then
				if ! chmod "$mode" "$backup"; then
					printf 'Warning: failed to apply recorded mode to backup: %s\n' "$backup" >&2
					failed=true
					continue
				fi
			fi
			if [[ -L "$target" ]]; then
				if ! rm -f "$target"; then
					printf 'Warning: failed to remove owned link before restoring backup: %s\n' "$target" >&2
					failed=true
					continue
				fi
			fi
			if [[ -e "$target" || -L "$target" ]]; then
				printf 'Warning: target still present after removing owned link: %s\n' "$target" >&2
				failed=true
				continue
			fi
			if ! mv "$backup" "$target"; then
				printf 'Warning: failed to restore backup %s to %s\n' "$backup" "$target" >&2
				failed=true
				continue
			fi
			if ! target_digest="$(path_digest "$target" 2>/dev/null)"; then
				printf 'Warning: failed to compute restored target digest for %s; retry state retained.\n' "$target" >&2
				failed=true
				continue
			fi
			if ! operation_digest_matches "$digest" "$target_digest"; then
				printf 'Warning: restored target does not match recorded backup content: %s\n' "$target" >&2
				failed=true
				continue
			fi
			if [[ "$mode" != "-" && -f "$target" && ! -L "$target" ]]; then
				actual_mode="$(read_mode "$target" 2>/dev/null || true)"
				if [[ "$actual_mode" != "$mode" ]]; then
					printf 'Warning: restored target mode does not match recorded mode: %s\n' "$target" >&2
					failed=true
				fi
			fi
			continue
		fi
		if [[ -e "$target" || -L "$target" ]]; then
			if ! target_digest="$(path_digest "$target" 2>/dev/null)"; then
				printf 'Warning: failed to compute digest for existing target %s; preserving state for retry.\n' "$target" >&2
				failed=true
				continue
			fi
			if operation_digest_matches "$digest" "$target_digest"; then
				if [[ "$mode" == "-" || ( -f "$target" && ! -L "$target" && "$(read_mode "$target" 2>/dev/null || true)" == "$mode" ) ]]; then
					continue
				fi
			fi
			printf 'Warning: backup missing and target does not match recorded original state: %s\n' "$target" >&2
			failed=true
			continue
		fi
		printf 'Warning: backup missing and target is absent; cannot restore original state for: %s\n' "$target" >&2
		failed=true
	done < "$operation_manifest"

	if [[ "$failed" == true ]]; then
		printf 'Error: rollback encountered failures; ambiguous files and backups were left untouched and retry state was retained at %s.\n' "$operation_dir" >&2
		printf 'Resolve the warnings above manually, then rerun setup-config.sh --rollback.\n' >&2
		return 1
	fi
	if ! restore_previous_state_file "$managed_manifest" "$previous_manifest_snapshot" "$previous_manifest_present"; then
		printf 'Error: rollback encountered failures while restoring original manifest state; retry state retained at %s.\n' "$operation_dir" >&2
		return 1
	fi
	if ! restore_previous_state_file "$profile_file" "$previous_profile_snapshot" "$previous_profile_present"; then
		printf 'Error: rollback encountered failures while restoring original profile state; retry state retained at %s.\n' "$operation_dir" >&2
		return 1
	fi
	if ! rm -rf "$operation_dir"; then
		printf 'Error: rollback encountered failures while cleaning up recorded state at %s; retry state retained.\n' "$operation_dir" >&2
		return 1
	fi
	printf 'Rollback complete; recorded links reversed and verified backups restored.\n'
	return 0
}

if [[ "$rollback_mode" == true ]]; then
	if perform_rollback; then
		exit 0
	fi
	exit 1
fi

load_operation_record() {
	local row_action row_target row_source row_backup row_mode row_digest row_extra
	local state_key state_value state_extra
	local seen_manifest=false seen_profile=false
	if [[ ! -d "$operation_dir" || -L "$operation_dir" ]]; then
		return 1
	fi
	if [[ ! -f "$operation_dir/links.tsv" || -L "$operation_dir/links.tsv" || ! -f "$operation_dir/previous-state.tsv" || -L "$operation_dir/previous-state.tsv" ]]; then
		return 1
	fi
	if ! operation_links_file_shape_valid "$operation_dir/links.tsv" || ! operation_file_has_final_newline "$operation_dir/previous-state.tsv"; then
		return 1
	fi
	while IFS=$'\t' read -r state_key state_value state_extra; do
		[[ -n "$state_key" ]] || continue
		[[ -z "$state_extra" ]] || return 1
		case "$state_key:$state_value" in
			manifest:present)
				[[ "$seen_manifest" == false ]] || return 1
				seen_manifest=true
				[[ -f "$operation_dir/previous-managed-links.tsv" && ! -L "$operation_dir/previous-managed-links.tsv" ]] || return 1
				;;
			manifest:absent)
				[[ "$seen_manifest" == false ]] || return 1
				seen_manifest=true
				;;
			profile:present)
				[[ "$seen_profile" == false ]] || return 1
				seen_profile=true
				[[ -f "$operation_dir/previous-profile" && ! -L "$operation_dir/previous-profile" ]] || return 1
				;;
			profile:absent)
				[[ "$seen_profile" == false ]] || return 1
				seen_profile=true
				;;
			*)
				return 1
				;;
		esac
	done < "$operation_dir/previous-state.tsv"
	[[ "$seen_manifest" == true && "$seen_profile" == true ]] || return 1
	while IFS=$'\t' read -r row_action row_target row_source row_backup row_mode row_digest row_extra; do
		[[ -n "$row_action" ]] || continue
		[[ -z "$row_extra" ]] || return 1
		case "$row_action" in
			create)
				[[ "$row_backup" == "-" && "$row_mode" == "-" && "$row_digest" == "-" ]] || return 1
				;;
			replace)
				[[ -n "$row_backup" && "$row_backup" != "-" && "$row_backup" == /* && -n "$row_mode" && -n "$row_digest" && "$row_digest" != "-" ]] || return 1
				[[ "$row_mode" == "-" || "$row_mode" =~ ^[0-7]+$ ]] || return 1
				operation_digest_valid "$row_digest" || return 1
				case "$row_digest" in
					file:*) [[ "$row_mode" != "-" ]] || return 1 ;;
					link:*) [[ "$row_mode" == "-" ]] || return 1 ;;
				esac
				;;
			*)
				return 1
				;;
		esac
		[[ -n "$row_target" && "$row_target" == /* && -n "$row_source" && "$row_source" == /* ]] || return 1
		path_has_parent_components "$row_target" && return 1
		path_has_parent_components "$row_source" && return 1
		op_actions+=("$row_action")
		op_targets+=("$row_target")
		op_sources+=("$row_source")
		op_backups+=("$row_backup")
		op_modes+=("$row_mode")
		op_digests+=("$row_digest")
	done < "$operation_dir/links.tsv"
	return 0
}

write_operation_rows() {
	local index
	for ((index = 0; index < ${#op_targets[@]}; index++)); do
		if ! printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
			"${op_actions[$index]}" "${op_targets[$index]}" "${op_sources[$index]}" \
			"${op_backups[$index]}" "${op_modes[$index]}" "${op_digests[$index]}"; then
			return 1
		fi
	done
	return 0
}

record_operation_change() {
	local action="$1"
	local target="$2"
	local source="$3"
	local backup="$4"
	local mode="$5"
	local digest="$6"
	local index found=-1
	for ((index = 0; index < ${#op_targets[@]}; index++)); do
		if [[ "${op_targets[$index]}" == "$target" ]]; then
			found=$index
			break
		fi
	done
	if (( found >= 0 )); then
		if [[ "${op_actions[$found]}" == replace && "$action" == create ]]; then
			if [[ "${op_sources[$found]}" != "$source" ]]; then
				op_sources[found]="$source"
				operation_modified=true
			fi
			return 0
		fi
		if [[ "${op_actions[$found]}" != "$action" || "${op_sources[$found]}" != "$source" || "${op_backups[$found]}" != "$backup" || "${op_modes[$found]}" != "$mode" || "${op_digests[$found]}" != "$digest" ]]; then
			op_actions[found]="$action"
			op_sources[found]="$source"
			op_backups[found]="$backup"
			op_modes[found]="$mode"
			op_digests[found]="$digest"
			operation_modified=true
		fi
		return 0
	fi
	op_actions+=("$action")
	op_targets+=("$target")
	op_sources+=("$source")
	op_backups+=("$backup")
	op_modes+=("$mode")
	op_digests+=("$digest")
	operation_modified=true
}

prepare_operation_record() {
	local temp_operation temp_file previous_state
	if [[ "$operation_exists" == true ]]; then
		[[ "$operation_modified" == true ]] || return 0
		temp_file="$(mktemp "$operation_dir/.links.XXXXXX")" || return 1
		if ! write_operation_rows > "$temp_file"; then
			rm -f "$temp_file"
			return 1
		fi
		if ! chmod 600 "$temp_file"; then
			rm -f "$temp_file"
			return 1
		fi
		if ! mv -f "$temp_file" "$operation_dir/links.tsv"; then
			rm -f "$temp_file"
			return 1
		fi
		operation_modified=false
		return 0
	fi
	ensure_directory "$state_dir" || return 1
	temp_operation="$(mktemp -d "$state_dir/.rollback-operation.XXXXXX")" || return 1
	if ! chmod 700 "$temp_operation"; then
		rm -rf "$temp_operation"
		return 1
	fi
	if ! write_operation_rows > "$temp_operation/links.tsv"; then
		rm -rf "$temp_operation"
		return 1
	fi
	if ! chmod 600 "$temp_operation/links.tsv"; then
		rm -rf "$temp_operation"
		return 1
	fi
	previous_state="$temp_operation/previous-state.tsv"
	: > "$previous_state" || {
		rm -rf "$temp_operation"
		return 1
	}
	if [[ -f "$managed_manifest" && ! -L "$managed_manifest" ]]; then
		if ! cp -p "$managed_manifest" "$temp_operation/previous-managed-links.tsv"; then
			rm -rf "$temp_operation"
			return 1
		fi
		printf 'manifest\tpresent\n' >> "$previous_state" || {
			rm -rf "$temp_operation"
			return 1
		}
	elif [[ -e "$managed_manifest" || -L "$managed_manifest" ]]; then
		rm -rf "$temp_operation"
		return 1
	else
		printf 'manifest\tabsent\n' >> "$previous_state" || {
			rm -rf "$temp_operation"
			return 1
		}
	fi
	if [[ -f "$profile_file" && ! -L "$profile_file" ]]; then
		if ! cp -p "$profile_file" "$temp_operation/previous-profile"; then
			rm -rf "$temp_operation"
			return 1
		fi
		printf 'profile\tpresent\n' >> "$previous_state" || {
			rm -rf "$temp_operation"
			return 1
		}
	elif [[ -e "$profile_file" || -L "$profile_file" ]]; then
		rm -rf "$temp_operation"
		return 1
	else
		printf 'profile\tabsent\n' >> "$previous_state" || {
			rm -rf "$temp_operation"
			return 1
		}
	fi
	if ! chmod 600 "$previous_state"; then
		rm -rf "$temp_operation"
		return 1
	fi
	if ! mv "$temp_operation" "$operation_dir"; then
		rm -rf "$temp_operation"
		return 1
	fi
	operation_created=true
	operation_exists=true
	operation_modified=false
	return 0
}

if [[ -e "$operation_dir" || -L "$operation_dir" ]]; then
	if ! load_operation_record; then
		printf 'Error: existing rollback operation state is invalid at %s; refusing to overwrite it. Review the state manually before rerunning setup.\n' "$operation_dir" >&2
		exit 1
	fi
	operation_exists=true
fi

for ((i = 0; i < ${#seed_sources[@]}; i++)); do
	source="${seed_sources[$i]}"
	target="${seed_targets[$i]}"
	if [[ ! -f "$source" || -L "$source" ]]; then
		printf 'Error: missing regular repository file: %s\n' "$source" >&2
		exit 1
	fi
	canonicalize_target "$target"
	canonical_target="$NORMALIZED_TARGET"
	if [[ "$canonical_target" == "$source" ]]; then
		printf 'Error: source and destination are the same path: %s\n' "$source" >&2
		exit 1
	fi
	if [[ -d "$canonical_target" ]]; then
		printf 'Error: refusing to replace directory: %s\n' "$canonical_target" >&2
		exit 1
	fi
	canonical_seed_targets+=("$canonical_target")
	all_targets+=("$canonical_target")
done

for ((i = 0; i < ${#empty_targets[@]}; i++)); do
	target="${empty_targets[$i]}"
	canonicalize_target "$target"
	canonical_target="$NORMALIZED_TARGET"
	if [[ -d "$canonical_target" ]]; then
		printf 'Error: refusing to replace directory: %s\n' "$canonical_target" >&2
		exit 1
	fi
	canonical_empty_targets+=("$canonical_target")
	all_targets+=("$canonical_target")
done

for ((i = 0; i < ${#all_targets[@]}; i++)); do
	if [[ -e "${all_targets[$i]}" && ! -f "${all_targets[$i]}" && ! -L "${all_targets[$i]}" ]]; then
		printf 'Error: refusing to replace non-file: %s\n' "${all_targets[$i]}" >&2
		exit 1
	fi
	for ((j = i + 1; j < ${#all_targets[@]}; j++)); do
		if [[ "${all_targets[$i]}" == "${all_targets[$j]}" ]]; then
			printf 'Error: multiple managed sources target the same path: %s\n' "${all_targets[$i]}" >&2
			exit 1
		fi
	done
done

backup_needed=false
for ((i = 0; i < ${#link_sources[@]}; i++)); do
	target="${canonical_link_targets[$i]}"
	source="${link_sources[$i]}"
	if [[ -L "$target" ]] && [[ "$(readlink "$target")" == "$source" ]]; then
		continue
	fi
	if [[ -e "$target" || -L "$target" ]]; then
		backup_needed=true
	fi
done

backup_root=''
if [[ "$backup_needed" == true ]]; then
	backup_probe="$state_home/dotfiles/.probe"
	canonicalize_target "$backup_probe"
	backup_root="${NORMALIZED_TARGET%/*}"
	case "$backup_root" in
		"$repo_dir"|"$repo_dir"/*)
			printf 'Error: backup directory resolves inside the checkout: %s\n' "$backup_root" >&2
			exit 1
			;;
	esac
fi

created_dirs=()
undo_targets=()
undo_sources=()
undo_backups=()
undo_modes=()
undo_seeds=()
backup_dir=''
ai_temp_file=''
committed=false
rolling_back=false

ensure_directory() {
	local directory="$1"
	local parent
	if [[ -d "$directory" ]]; then
		return 0
	fi
	if [[ -e "$directory" || -L "$directory" ]]; then
		printf 'Error: path is not a directory: %s\n' "$directory" >&2
		return 1
	fi
	parent="${directory%/*}"
	[[ -n "$parent" ]] || parent="/"
	if [[ "$parent" == "$directory" ]]; then
		printf 'Error: cannot create directory: %s\n' "$directory" >&2
		return 1
	fi
	ensure_directory "$parent"
	created_dirs+=("$directory")
	mkdir "$directory"
}

append_manifest() {
	printf '%s\t%s\t%s\n' "$1" "$2" "${3:-}" >> "$backup_dir/manifest.tsv"
}

snapshot_private_entry() {
	local source="$1"
	local destination="$backup_dir/private/${source#/}"
	local mode=''
	if [[ ! -e "$source" && ! -L "$source" ]]; then
		return 0
	fi
	if [[ ! -f "$source" && ! -L "$source" ]]; then
		printf 'Error: private configuration is not a file: %s\n' "$source" >&2
		return 1
	fi
	if [[ ! -L "$source" ]]; then
		mode="$(read_mode "$source")"
	fi
	ensure_directory "${destination%/*}"
	cp -P "$source" "$destination"
	if [[ -f "$destination" && ! -L "$destination" ]]; then
		chmod 600 "$destination"
	fi
	append_manifest "$source" "$destination" "$mode"
}

prune_managed_links() {
	local old_target desired current
	local keep
	local failed=false
	if (( ${#previous_links[@]} > 0 )); then
		for old_target in "${previous_links[@]}"; do
			keep=false
			for desired in "${canonical_link_targets[@]}"; do
				if [[ "$old_target" == "$desired" ]]; then
					keep=true
					break
				fi
			done
			[[ "$keep" == true ]] && continue
			[[ -L "$old_target" ]] || continue
			current="$(readlink "$old_target" 2>/dev/null || true)"
			case "$current" in
				"$repo_dir"|"$repo_dir"/*)
					if [[ ! -e "$current" ]]; then
						rm -f "$old_target" || failed=true
					fi
					;;
			esac
		done
	fi
	[[ "$failed" == false ]]
}

write_managed_links() {
	local temp_file
	ensure_directory "${managed_manifest%/*}"
	temp_file="$(mktemp "${managed_manifest}.XXXXXX")"
	printf '%s\n' "${canonical_link_targets[@]}" > "$temp_file"
	chmod 600 "$temp_file"
	mv -f "$temp_file" "$managed_manifest"
}

rollback() {
	local status=$?
	local index target source backup seed mode
	local restore_failed=false
	if [[ "$committed" == true || "$rolling_back" == true ]]; then
		return
	fi
	rolling_back=true
	trap - EXIT HUP INT TERM
	set +e
	if [[ -n "$ai_temp_file" && ( -e "$ai_temp_file" || -L "$ai_temp_file" ) ]]; then
		rm -f "$ai_temp_file" || restore_failed=true
	fi
	if [[ "$operation_created" == true && -n "$operation_dir" && ( -e "$operation_dir" || -L "$operation_dir" ) ]]; then
		rm -rf "$operation_dir" || restore_failed=true
	fi
	for ((index = ${#undo_seeds[@]} - 1; index >= 0; index--)); do
		seed="${undo_seeds[$index]}"
		rm -f "$seed" || restore_failed=true
	done
	for ((index = ${#undo_targets[@]} - 1; index >= 0; index--)); do
		target="${undo_targets[$index]}"
		source="${undo_sources[$index]}"
		backup="${undo_backups[$index]}"
		mode="${undo_modes[$index]}"
		if [[ -L "$target" ]] && [[ "$(readlink "$target" 2>/dev/null)" == "$source" ]]; then
			rm -f "$target" || restore_failed=true
		fi
		if [[ -n "$backup" && ( -e "$backup" || -L "$backup" ) ]]; then
			if [[ ! -e "$target" && ! -L "$target" ]]; then
				if mv "$backup" "$target"; then
					if [[ -n "$mode" ]]; then
						chmod "$mode" "$target" || restore_failed=true
					fi
				else
					restore_failed=true
				fi
			else
				restore_failed=true
			fi
		fi
	done
	if [[ -n "$backup_dir" && -d "$backup_dir" ]]; then
		if [[ "$restore_failed" == true ]]; then
			printf 'Automatic restoration was incomplete; backups retained at %s\n' "$backup_dir" >&2
		else
			rm -rf "$backup_dir"
		fi
	fi
	for ((index = ${#created_dirs[@]} - 1; index >= 0; index--)); do
		rmdir "${created_dirs[$index]}" 2>/dev/null
	done
	exit "$status"
}

trap rollback EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ "$backup_needed" == true ]]; then
	ensure_directory "$backup_root"
	backup_stamp="$(date '+%Y%m%d-%H%M%S')"
	backup_dir="$(mktemp -d "$backup_root/dotfiles-setup-$backup_stamp.XXXXXXXX")"
	chmod 700 "$backup_dir"
	for private_path in \
		"$home_dir/.zsh_local" \
		"$home_dir/.zshenv_local" \
		"$home_dir/.config/dotfiles/setup.local.bash"; do
		snapshot_private_entry "$private_path"
	done
fi

if [[ "$full_setup" == true ]]; then
	ensure_directory "${ai_generated_file%/*}"
	ai_temp_file="$(mktemp "${ai_generated_file%/*}/.AGENTS.md.XXXXXX")"
	XDG_CONFIG_HOME="$config_home" DOTFILES_DIR="$repo_dir" \
		"$repo_dir/bin/dotfiles-ai-build" --output "$ai_temp_file"
fi

for ((i = 0; i < ${#link_sources[@]}; i++)); do
	source="${link_sources[$i]}"
	target="${canonical_link_targets[$i]}"
	if [[ -L "$target" ]] && [[ "$(readlink "$target")" == "$source" ]]; then
		continue
	fi
	backup=''
	mode=''
	if [[ -e "$target" || -L "$target" ]]; then
		backup="$backup_dir/originals/${target#/}"
		if [[ -f "$target" && ! -L "$target" ]]; then
			mode="$(read_mode "$target")"
		fi
	fi
	undo_targets+=("$target")
	undo_sources+=("$source")
	undo_backups+=("$backup")
	undo_modes+=("$mode")
	operation_action='create'
	operation_backup='-'
	operation_mode='-'
	operation_digest='-'
	if [[ -n "$backup" ]]; then
		ensure_directory "${backup%/*}"
		mv "$target" "$backup"
		if [[ -f "$backup" && ! -L "$backup" ]]; then
			chmod 600 "$backup"
		fi
		append_manifest "$target" "$backup" "$mode"
		operation_action='replace'
		operation_backup="$backup"
		operation_mode="${mode:--}"
		if ! operation_digest="$(path_digest "$backup")"; then
			printf 'Error: could not record backup state for %s\n' "$backup" >&2
			exit 1
		fi
	fi
	ensure_directory "${target%/*}"
	ln -s "$source" "$target"
	record_operation_change "$operation_action" "$target" "$source" "$operation_backup" "$operation_mode" "$operation_digest"
done

for ((i = 0; i < ${#seed_sources[@]}; i++)); do
	source="${seed_sources[$i]}"
	target="${canonical_seed_targets[$i]}"
	if [[ -e "$target" || -L "$target" ]]; then
		continue
	fi
	ensure_directory "${target%/*}"
	undo_seeds+=("$target")
	cp -P "$source" "$target"
	chmod 600 "$target"
done

for ((i = 0; i < ${#empty_targets[@]}; i++)); do
	target="${canonical_empty_targets[$i]}"
	if [[ -e "$target" || -L "$target" ]]; then
		continue
	fi
	ensure_directory "${target%/*}"
	undo_seeds+=("$target")
	: > "$target"
	chmod 600 "$target"
done

if [[ "$full_setup" == true ]]; then
	mv -f "$ai_temp_file" "$ai_generated_file"
	ai_temp_file=''
fi

if ! prepare_operation_record; then
	printf 'Error: failed to record rollback operation state; setup changes were rolled back.\n' >&2
	exit 1
fi

committed=true
trap - EXIT HUP INT TERM
if ! prune_managed_links; then
	printf 'Warning: some stale managed links could not be removed.\n' >&2
fi
write_managed_links
ensure_directory "${profile_file%/*}"
profile_temp="$(mktemp "${profile_file}.XXXXXX")"
if [[ "$full_setup" == true ]]; then
	printf 'full\n' > "$profile_temp"
else
	printf 'minimal\n' > "$profile_temp"
fi
chmod 600 "$profile_temp"
mv -f "$profile_temp" "$profile_file"
printf 'Configuration links point to %s\n' "$repo_dir"
if [[ -n "$backup_dir" ]]; then
	printf 'Backups stored under %s\n' "$backup_dir"
fi
