#!/usr/bin/env bash
set -euo pipefail
umask 077

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
gui_setup=false
dufs_setup=false
while (( $# > 0 )); do
	case "$1" in
		--gui)
			gui_setup=true
			shift
			;;
		--dufs)
			dufs_setup=true
			shift
			;;
		--help|-h)
			printf 'Usage: setup-config.sh [--gui] [--dufs]\n'
			printf '  --gui          Include Ghostty and browser configuration.\n'
			printf '  --dufs         Include the opt-in Mise dufs fragment.\n'
			exit 0
			;;
		*)
			printf 'Unknown option: %s\n' "$1" >&2
			exit 64
			;;
	esac
done

config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
zsh_dir="${ZDOTDIR:-$HOME}"
mise_config_dir="${MISE_CONFIG_DIR:-$config_home/mise}"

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
add_empty "$HOME/.zsh_local"
add_empty "$HOME/.zshenv_local"
add_empty "$HOME/.config/dotfiles/setup.local.bash"

add_link "$repo_dir/bin/dotfiles-cli-install" "$HOME/.local/bin/dotfiles-cli-install"
add_link "$repo_dir/bin/dotfiles-cli-update" "$HOME/.local/bin/dotfiles-cli-update"
add_link "$repo_dir/bin/dotfiles-rustup-update" "$HOME/.local/bin/dotfiles-rustup-update"
add_link "$repo_dir/bin/rustup-report" "$HOME/.local/bin/rustup-report"
add_link "$repo_dir/bin/zellij-fork" "$HOME/.local/bin/zellij-fork"
add_link "$repo_dir/.config/mise/conf.d/00-dotfiles.toml" "$mise_config_dir/conf.d/00-dotfiles.toml"
add_link "$repo_dir/.config/zellij/config.kdl" "$config_home/zellij/config.kdl"
add_link "$repo_dir/nvim/init.vim" "$config_home/nvim/init.vim"
add_link "$repo_dir/nvim/init.vim" "$HOME/.vimrc"
add_link "$repo_dir/opencode/plugins/deepseek-pricing/index.ts" "$config_home/opencode/plugins/deepseek-pricing/index.ts"
add_link "$repo_dir/opencode/plugins/deepseek-pricing/schedule.mjs" "$config_home/opencode/plugins/deepseek-pricing/schedule.mjs"
add_link "$repo_dir/opencode/plugins/deepseek-pricing/tui.tsx" "$config_home/opencode/plugins/deepseek-pricing/tui.tsx"
add_link "$repo_dir/ai/skills/system-audit/SKILL.md" "$config_home/opencode/skills/system-audit/SKILL.md"
add_link "$repo_dir/ai/skills/system-audit/SKILL.md" "$HOME/.claude/skills/system-audit/SKILL.md"
add_link "$repo_dir/ai/skills/system-audit/SKILL.md" "$HOME/.agents/skills/system-audit/SKILL.md"
ai_generated_file="$config_home/ai/AGENTS.md"
add_link "$ai_generated_file" "$HOME/.claude/CLAUDE.md"
add_link "$ai_generated_file" "$config_home/opencode/AGENTS.md"

mise_fragment_target="$mise_config_dir/conf.d/00-dotfiles.toml"
if [[ -e "$mise_fragment_target" || -L "$mise_fragment_target" ]]; then
	if [[ ! -L "$mise_fragment_target" || ! "$mise_fragment_target" -ef "$repo_dir/.config/mise/conf.d/00-dotfiles.toml" ]]; then
		printf 'Error: refusing to replace unrelated Mise configuration fragment: %s\nMove or remove it, then rerun setup-config.sh.\n' "$mise_fragment_target" >&2
		exit 1
	fi
fi

if [[ "$gui_setup" == true ]]; then
	add_link "$repo_dir/.config/ghostty/config.ghostty" "$config_home/ghostty/config.ghostty"
	add_link "$repo_dir/opencode/commands/web-debug.md" "$config_home/opencode/commands/web-debug.md"
	add_seed "$repo_dir/.config/cd4a/config.json" "$config_home/cd4a/config.json"
fi

if [[ "$dufs_setup" == true ]]; then
	dufs_mise_fragment_target="$mise_config_dir/conf.d/10-dotfiles-dufs.toml"
	if [[ -e "$dufs_mise_fragment_target" || -L "$dufs_mise_fragment_target" ]]; then
		if [[ ! -L "$dufs_mise_fragment_target" || ! "$dufs_mise_fragment_target" -ef "$repo_dir/.config/mise/conf.d/10-dotfiles-dufs.toml" ]]; then
			printf 'Error: refusing to replace unrelated Mise configuration fragment: %s\nMove or remove it, then rerun setup-config.sh --dufs.\n' "$dufs_mise_fragment_target" >&2
			exit 1
		fi
	fi
	add_link "$repo_dir/.config/mise/conf.d/10-dotfiles-dufs.toml" "$dufs_mise_fragment_target"
fi

backup_root="$state_home/dotfiles/backups"
backup_dir=''

backup_target() {
	local target="$1"
	local destination
	if [[ -z "$backup_dir" ]]; then
		mkdir -p "$backup_root"
		backup_dir="$(mktemp -d "$backup_root/$(date '+%Y%m%d-%H%M%S').XXXXXX")"
	fi
	destination="$backup_dir/${target#/}"
	mkdir -p "${destination%/*}"
	mv "$target" "$destination"
}

link_file() {
	local source="$1"
	local target="$2"
	if [[ ! -f "$source" ]]; then
		printf 'Error: missing repository file: %s\n' "$source" >&2
		exit 1
	fi
	if [[ -L "$target" && "$target" -ef "$source" ]]; then
		return
	fi
	if [[ -e "$target" || -L "$target" ]]; then
		backup_target "$target"
	fi
	mkdir -p "${target%/*}"
	ln -s "$source" "$target"
}

seed_file() {
	local source="$1"
	local target="$2"
	if [[ -e "$target" || -L "$target" ]]; then
		return
	fi
	mkdir -p "${target%/*}"
	cp "$source" "$target"
	chmod 600 "$target"
}

mkdir -p "${ai_generated_file%/*}"
ai_temp_file="$(mktemp "${ai_generated_file%/*}/.AGENTS.md.XXXXXX")"
cat "$repo_dir/ai/AGENTS.md" > "$ai_temp_file"
ai_local_file="$config_home/ai/AGENTS.local.md"
if [[ -s "$ai_local_file" ]]; then
	printf '\n' >> "$ai_temp_file"
	cat "$ai_local_file" >> "$ai_temp_file"
fi
if [[ -e "$ai_generated_file" || -L "$ai_generated_file" ]]; then
	if [[ -L "$ai_generated_file" || ! -f "$ai_generated_file" ]] || ! cmp -s "$ai_temp_file" "$ai_generated_file"; then
		backup_target "$ai_generated_file"
	fi
fi
chmod 0444 "$ai_temp_file"
mv -f "$ai_temp_file" "$ai_generated_file"

for ((i = 0; i < ${#link_sources[@]}; i++)); do
	link_file "${link_sources[$i]}" "${link_targets[$i]}"
done

for ((i = 0; i < ${#seed_sources[@]}; i++)); do
	seed_file "${seed_sources[$i]}" "${seed_targets[$i]}"
done

for target in "${empty_targets[@]}"; do
	if [[ -e "$target" || -L "$target" ]]; then
		continue
	fi
	mkdir -p "${target%/*}"
	: > "$target"
	chmod 600 "$target"
done

printf 'Configuration links point to %s\n' "$repo_dir"
if [[ -n "$backup_dir" ]]; then
	printf 'Backups stored under %s\n' "$backup_dir"
fi
