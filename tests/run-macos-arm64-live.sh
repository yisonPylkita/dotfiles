#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2016,SC2024
set -euo pipefail

script_dir="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/live-common.sh
source "$script_dir/live-common.sh"

repo_dir="$(cd -P "$script_dir/.." && pwd)"

[[ "$(uname -s)" == "Darwin" ]] || live_fail "this harness requires macOS"
[[ "$(uname -m)" == "arm64" ]] || live_fail "this harness requires Apple Silicon arm64"

mise_bin="${MISE_BIN:-$(command -v mise || true)}"
if [[ -z "$mise_bin" || ! -x "$mise_bin" ]]; then
	live_fail "mise was not found; set MISE_BIN=/path/to/mise or put mise on PATH"
fi
mise_dir="$(cd -P "$(dirname "$mise_bin")" && pwd -P)"
mise_bin="$mise_dir/${mise_bin##*/}"
python_bin="$(command -v python3 || true)"
[[ -n "$python_bin" ]] || live_fail "python3 is required"
jq_bin="$(command -v jq || true)"
[[ -n "$jq_bin" ]] || live_fail "jq is required"
zsh_bin="$(command -v zsh || true)"
[[ -n "$zsh_bin" ]] || live_fail "zsh is required"
jq_dir="$(cd -P "$(dirname "$jq_bin")" && pwd -P)"
live_path="$mise_dir:$jq_dir:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
user_name="$(id -un)"

evidence_dir="${EVIDENCE_DIR:-${TMPDIR:-/tmp}/dotfiles-macos-arm64-live-evidence}"
case "$evidence_dir" in
	"$repo_dir"|"$repo_dir"/*)
		printf 'Error: EVIDENCE_DIR must be outside the checkout: %s\n' "$evidence_dir" >&2
		exit 1
		;;
esac
mkdir -p "$evidence_dir"
evidence_dir="$(cd -P "$evidence_dir" && pwd -P)"
case "$evidence_dir" in
	"$repo_dir"|"$repo_dir"/*)
		printf 'Error: EVIDENCE_DIR must be outside the checkout: %s\n' "$evidence_dir" >&2
		exit 1
		;;
esac

tmp_root="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-macos-live.XXXXXX")"
tmp_root="$(cd -P "$tmp_root" && pwd -P)"
keep_tmp="${KEEP_TMP:-0}"
cleanup() {
	local status=$?
	if [[ "$keep_tmp" == "1" ]]; then
		printf 'Keeping temporary root %s\n' "$tmp_root" >&2
	else
		rm -rf "$tmp_root"
	fi
	exit "$status"
}
trap cleanup EXIT HUP INT TERM

now_ms() {
	"$python_bin" -c 'import time; print(int(time.time() * 1000))'
}

checkout="$tmp_root/dotfiles"
mkdir -p "$checkout"
COPYFILE_DISABLE=1 tar --no-xattrs -C "$repo_dir" \
	--exclude=.git \
	--exclude=.DS_Store \
	--exclude=__pycache__ \
	--exclude=.ruff_cache \
	--exclude=.zsh_local \
	--exclude=.zshenv_local \
	--exclude=.config/dotfiles/setup.local.bash \
	--exclude='.env' \
	--exclude='.env.*' \
	--exclude='*.pem' \
	--exclude='*.key' \
	--exclude='._*' \
	-cf - . | tar -xf - -C "$checkout"

config_file="$checkout/.config/mise/conf.d/00-dotfiles.toml"
configured_tools_file="$tmp_root/configured-tools.txt"
"$python_bin" - "$config_file" > "$configured_tools_file" <<'PY'
import sys, tomllib
tools = tomllib.loads(open(sys.argv[1], encoding="utf-8").read())["tools"]
if not tools:
    raise SystemExit("no tools configured")
print("\n".join(sorted(tools)))
PY

scratch="$tmp_root/scratch"
mkdir -p "$scratch"

full_home="$tmp_root/home-full"
full_config="$tmp_root/full-config"
full_data="$tmp_root/full-data"
full_cache="$tmp_root/full-cache"
full_state="$tmp_root/full-state"
mkdir -p "$full_home" "$full_config" "$full_data" "$full_cache" "$full_state"
live_mise_data="$full_data/mise"
full_env=(
	"HOME=$full_home"
	"USER=$user_name"
	"LOGNAME=$user_name"
	"SHELL=/bin/bash"
	"PATH=$live_path"
	"TERM=xterm-256color"
	"LANG=en_US.UTF-8"
	"XDG_CONFIG_HOME=$full_config"
	"XDG_DATA_HOME=$full_data"
	"XDG_CACHE_HOME=$full_cache"
	"XDG_STATE_HOME=$full_state"
	"DOTFILES_MISE_BIN=$mise_bin"
	"LIVE_MISE_DATA=$live_mise_data"
)

run_full() {
	env -i "${full_env[@]}" "$@"
}

run_full_log() {
	local label="$1"
	shift
	local log="$evidence_dir/$label.log"
	if run_full "$@" >"$log" 2>&1; then
		return 0
	fi
	tail -120 "$log" >&2 || true
	live_fail "$label exited nonzero"
}

run_full_zsh_log() {
	local cwd="$1"
	local label="$2"
	shift 2
	local log="$evidence_dir/$label.log"
	if (cd "$cwd" && env -i "${full_env[@]}" "$@") >"$log" 2>&1; then
		return 0
	fi
	tail -120 "$log" >&2 || true
	live_fail "$label exited nonzero"
}

resolve_path() {
	"$python_bin" -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$1"
}

mise_version_output="$(run_full "$mise_bin" --version 2>/dev/null || true)"
{
	printf 'Host: %s %s\n' "$(uname -s)" "$(uname -m)"
	printf 'Mise: %s at %s\n' "$mise_version_output" "$mise_bin"
	printf 'Python: %s\n' "$("$python_bin" --version 2>&1)"
	printf 'zsh: %s\n' "$("$zsh_bin" --version)"
} > "$evidence_dir/host.txt"

live_section "Minimal profile setup and shell wrappers"
min_home="$tmp_root/home-min"
min_config="$tmp_root/min-config"
min_data="$tmp_root/min-data"
min_cache="$tmp_root/min-cache"
min_state="$tmp_root/min-state"
mkdir -p "$min_home" "$min_config" "$min_data" "$min_cache" "$min_state"
min_env=(
	"HOME=$min_home"
	"USER=$user_name"
	"LOGNAME=$user_name"
	"SHELL=/bin/bash"
	"PATH=$live_path"
	"TERM=xterm-256color"
	"LANG=en_US.UTF-8"
	"XDG_CONFIG_HOME=$min_config"
	"XDG_DATA_HOME=$min_data"
	"XDG_CACHE_HOME=$min_cache"
	"XDG_STATE_HOME=$min_state"
)
if ! env -i "${min_env[@]}" bash "$checkout/setup-config.sh" >"$evidence_dir/minimal-setup.log" 2>&1; then
	tail -120 "$evidence_dir/minimal-setup.log" >&2 || true
	live_fail "minimal setup-config failed"
fi
live_assert_eq "$(cat "$min_state/dotfiles/profile")" "minimal" "minimal profile marker"
[[ -L "$min_home/.zshrc" ]] || live_fail "minimal .zshrc link missing"
[[ ! -e "$min_home/.local/bin/dotfiles-cli-update" ]] || live_fail "minimal profile linked full helper"
[[ ! -e "$min_config/mise" ]] || live_fail "minimal profile linked Mise configuration"
min_zdot="$tmp_root/min-zdot"
mkdir -p "$min_zdot"
ln -s "$min_home/.zshrc" "$min_zdot/.zshrc"
if ! env -i HOME="$min_home" USER="$user_name" LOGNAME="$user_name" ZDOTDIR="$min_zdot" \
	PATH="/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb LANG=en_US.UTF-8 \
	"$zsh_bin" -d -i -c 'alias la; update_tools; echo tools=$?; update_rust; echo rust=$?' \
	>"$evidence_dir/minimal-shell.log" 2>&1; then
	tail -120 "$evidence_dir/minimal-shell.log" >&2 || true
	live_fail "minimal shell wrapper test failed"
fi
live_assert_exact_line "$evidence_dir/minimal-shell.log" "la='ls -la'" "minimal la alias"
live_assert_exact_line "$evidence_dir/minimal-shell.log" "tools=0" "minimal update_tools skip"
live_assert_exact_line "$evidence_dir/minimal-shell.log" "rust=0" "minimal update_rust skip"

live_section "Full profile setup preserves originals and Cargo"
printf 'export ORIGINAL_ZSHRC=1\nexport PATH="$HOME/.cargo/bin:$PATH"\n' > "$full_home/.zshrc"
chmod 640 "$full_home/.zshrc"
external_vimrc="$tmp_root/external-vimrc"
printf 'external vim config\n' > "$external_vimrc"
ln -s "$external_vimrc" "$full_home/.vimrc"
unrelated_file="$full_config/dotfiles-keep.txt"
printf 'keep unrelated\n' > "$unrelated_file"
cargo_bin="$full_home/.cargo/bin"
rustup_home="$full_home/.rustup"
toolchain_bin="$rustup_home/toolchains/stable-aarch64-apple-darwin/bin"
mkdir -p "$cargo_bin" "$toolchain_bin"
printf '#!/bin/sh\necho "cargo 1.90.0"\n' > "$toolchain_bin/cargo"
printf '#!/bin/sh\necho "rustc 1.90.0 (fixture)"\n' > "$toolchain_bin/rustc"
chmod 755 "$toolchain_bin/cargo" "$toolchain_bin/rustc"
cat > "$cargo_bin/rustup" <<'EOF'
#!/bin/sh
name=${0##*/}
if [ "$name" = cargo ] && [ "$1" = "--version" ]; then
	printf 'cargo 1.90.0\n'
	exit 0
fi
if [ "$name" = rustc ] && [ "$1" = "--version" ]; then
	printf 'rustc 1.90.0 (fixture)\n'
	exit 0
fi
case "$1" in
	which)
		case "$2" in
			cargo|rustc)
				printf '%s\n' "$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin/$2"
				exit 0
				;;
		esac
		exit 1
		;;
	--version)
		printf 'rustup 1.28.0\n'
		exit 0
		;;
esac
exit 0
EOF
chmod 755 "$cargo_bin/rustup"
ln -s rustup "$cargo_bin/cargo"
ln -s rustup "$cargo_bin/rustc"
cargo_hash_before="$("$python_bin" -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$cargo_bin/rustup")"
run_full_log full-setup-config bash "$checkout/setup-config.sh" --gui
live_assert_eq "$(cat "$full_state/dotfiles/profile")" "full" "full profile marker"
[[ -L "$full_home/.zshrc" ]] || live_fail "full .zshrc link missing"
assert_link_target() {
	local link="$1"
	local expected="$2"
	[[ -L "$link" ]] || live_fail "missing managed link: $link"
	live_assert_eq "$(readlink "$link")" "$expected" "managed link target"
}
assert_link_target "$full_home/.zshrc" "$checkout/.zshrc"
assert_link_target "$full_home/.zshenv" "$checkout/.zshenv"
assert_link_target "$full_home/.zprofile" "$checkout/.zprofile"
assert_link_target "$full_home/.local/bin/dotfiles-cli-install" "$checkout/bin/dotfiles-cli-install"
assert_link_target "$full_home/.local/bin/dotfiles-cli-update" "$checkout/bin/dotfiles-cli-update"
assert_link_target "$full_home/.local/bin/dotfiles-rustup-update" "$checkout/bin/dotfiles-rustup-update"
assert_link_target "$full_config/mise/conf.d/00-dotfiles.toml" "$checkout/.config/mise/conf.d/00-dotfiles.toml"
backup_count_before="$(find "$full_state/dotfiles" -maxdepth 1 -type d -name 'dotfiles-setup-*' | wc -l | tr -d ' ')"
run_full_log full-setup-config-second bash "$checkout/setup-config.sh" --gui
[[ "$(find "$full_state/dotfiles" -maxdepth 1 -type d -name 'dotfiles-setup-*' | wc -l | tr -d ' ')" == "$backup_count_before" ]] || live_fail "second setup created an unexpected backup directory"
assert_link_target "$full_home/.zshrc" "$checkout/.zshrc"
assert_link_target "$full_config/mise/conf.d/00-dotfiles.toml" "$checkout/.config/mise/conf.d/00-dotfiles.toml"
if grep -q 'Backups stored under' "$evidence_dir/full-setup-config-second.log"; then
	live_fail "second setup unexpectedly reported new backups"
fi

live_section "Real Mise provisioning of configured native macOS ARM64 tools"
install_start="$(now_ms)"
run_full_log install-first bash "$checkout/bin/dotfiles-cli-install"
install_end="$(now_ms)"
printf 'first_install_ms=%s\n' "$((install_end - install_start))" > "$evidence_dir/install-timings.log"
ls_file="$tmp_root/mise-ls.tsv"
executables_file="$tmp_root/tool-executables.tsv"
write_ls_tsv() {
	run_full "$mise_bin" -C "$scratch" ls --global --json > "$tmp_root/mise-ls.json"
	"$python_bin" - "$tmp_root/mise-ls.json" "$configured_tools_file" > "$ls_file" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
configured = {line.strip() for line in open(sys.argv[2], encoding="utf-8") if line.strip()}
active = {
    key
    for key, entries in data.items()
    if any(entry.get("installed") and entry.get("active", True) for entry in entries)
}
if active != configured:
    sys.stderr.write(f"active installed tools {sorted(active)} != configured tools {sorted(configured)}\n")
    sys.exit(1)
for key in sorted(configured):
    for entry in data.get(key, []):
        if entry.get("installed") and entry.get("active", True):
            print(key, entry.get("version", ""), entry.get("install_path", ""), sep="\t")
PY
}
write_executables_tsv() {
	: > "$executables_file"
	while IFS=$'\t' read -r key version _; do
		run_full "$mise_bin" -C "$scratch" bin-paths --json "$key@$version" > "$tmp_root/bin-paths.json"
		"$python_bin" - "$key" "$version" "$tmp_root/bin-paths.json" >> "$executables_file" <<'PY'
import json, sys
key, version, serialized = sys.argv[1:4]
entries = json.load(open(serialized, encoding="utf-8"))
if not entries:
    sys.stderr.write(f"no executables for {key}@{version}\n")
    sys.exit(1)
for entry in entries:
    print(key, version, entry["name"], entry["path"], str(entry.get("symlink", False)).lower(), sep="\t")
PY
	done < "$ls_file"
}
write_ls_tsv
write_executables_tsv
[[ -s "$executables_file" ]] || live_fail "no configured Mise tool executables found"
: > "$evidence_dir/full-tools-paths.log"
: > "$evidence_dir/full-tools-versions.log"
: > "$evidence_dir/full-tool-commands.log"
while IFS=$'\t' read -r key version command path _; do
	resolved="$(resolve_path "$path")"
	case "$resolved" in
		"$live_mise_data"/installs/*) ;;
		*) live_fail "$command from $key did not resolve inside isolated Mise installs: $resolved" ;;
	esac
	[[ -x "$resolved" ]] || live_fail "$command is not executable: $resolved"
	file_output="$(file "$resolved")"
	case "$file_output" in
		*arm64*) ;;
		*) live_fail "$command is not native macOS ARM64: $file_output" ;;
	esac
	printf '%s\t%s\t%s\t%s\t%s\n' "$key" "$version" "$command" "$path" "$resolved" >> "$evidence_dir/full-tools-paths.log"
	printf '%s\t%s\n' "$key" "$command" >> "$evidence_dir/full-tool-commands.log"
	"$resolved" --version 2>&1 | head -1 >> "$evidence_dir/full-tools-versions.log" || true
	shim="$live_mise_data/shims/$command"
	[[ -L "$shim" ]] || live_fail "Mise shim missing for $command after normal install"
	live_assert_eq "$(resolve_path "$shim")" "$(resolve_path "$mise_bin")" "shim target for $command"
done < "$executables_file"
awk -F '\t' '$1 == "aqua:BurntSushi/ripgrep" && $3 == "rg" { found = 1 } END { exit !found }' "$executables_file" || \
	live_fail "ripgrep did not resolve to an executable named rg"
grep -q '^ripgrep [0-9]' "$evidence_dir/full-tools-versions.log" || live_fail "rg command is not ripgrep"
configured_commands="$(run_full "$mise_bin" -C "$scratch" bin-paths --bin-names | sort -u | tr '\n' ' ')"
[[ -n "$configured_commands" ]] || live_fail "no configured commands found"
full_env+=("LIVE_COMMANDS=$configured_commands")
run_full "$mise_bin" -C "$scratch" config ls > "$evidence_dir/mise-config-ls.log"
grep -q '00-dotfiles.toml' "$evidence_dir/mise-config-ls.log" || live_fail "Mise did not load dotfiles fragment"
live_assert_eq "$(run_full "$mise_bin" -C "$scratch" settings get jobs | tr -d '"')" "8" "jobs setting"
live_assert_eq "$(run_full "$mise_bin" -C "$scratch" settings get fetch_remote_versions_cache | tr -d '"')" "1h" "cache setting"
live_assert_eq "$(run_full "$mise_bin" -C "$scratch" settings get minimum_release_age | tr -d '"')" "24h" "release age setting"

tools_snapshot() {
	local out="$1"
	write_ls_tsv
	write_executables_tsv
	: > "$out"
	while IFS=$'\t' read -r key version command path _; do
		local resolved hash mtime
		resolved="$(resolve_path "$path")"
		hash="$(shasum -a 256 "$resolved" | awk '{print $1}')"
		mtime="$(stat -f '%m' "$resolved")"
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$command" "$version" "$hash" "$mtime" "$resolved" "$key" >> "$out"
	done < "$executables_file"
}

mise_cache_snapshot() {
	local base
	for base in "$full_cache/mise" "$live_mise_data/downloads"; do
		if [[ -d "$base" ]]; then
			find "$base" -type f ! -path '*/lockfiles/*' -exec stat -f '%N\t%z\t%m' {} \; | sort
		fi
	done
}

tools_snapshot "$evidence_dir/tools-before-repeat.tsv"
mise_cache_snapshot > "$evidence_dir/mise-cache-before-repeat.tsv"
broken_shim="$live_mise_data/shims/unrelated-broken"
ln -s /nonexistent/unrelated-target "$broken_shim"
repeat_start="$(now_ms)"
run_full_log install-second bash "$checkout/bin/dotfiles-cli-install"
repeat_end="$(now_ms)"
printf 'second_install_ms=%s\n' "$((repeat_end - repeat_start))" >> "$evidence_dir/install-timings.log"
tools_snapshot "$evidence_dir/tools-after-repeat.tsv"
diff -u "$evidence_dir/tools-before-repeat.tsv" "$evidence_dir/tools-after-repeat.tsv" || live_fail "repeat install changed managed binaries"
mise_cache_snapshot > "$evidence_dir/mise-cache-after-repeat.tsv"
diff -u "$evidence_dir/mise-cache-before-repeat.tsv" "$evidence_dir/mise-cache-after-repeat.tsv" || live_fail "repeat install changed Mise download cache"
if grep -Eq 'installed [1-9][0-9]* tools?|downloading' "$evidence_dir/install-second.log"; then
	live_fail "repeat install unexpectedly downloaded or installed tools"
fi

live_section "Interactive shell, Starship initialization, PATH order and rustup proxies"
full_login_cmd='
for c in ${=LIVE_COMMANDS}; do
  p=$(command -v "$c")
  printf "%s\t%s\n" "$c" "$p"
  case "$p" in "$LIVE_MISE_DATA"/shims/*) ;; *) exit 9 ;; esac
done
starship --version
rg --version | head -1
i=0
mise_i=0
cargo_i=0
for dir in $path; do
  i=$((i + 1))
  print -r -- "PATH_ENTRY:$i:$dir"
  if [[ "$mise_i" == 0 ]]; then
    case "$dir" in
      "$LIVE_MISE_DATA"/*) mise_i=$i ;;
    esac
  fi
  if [[ "$cargo_i" == 0 && "$dir" == "$HOME/.cargo/bin" ]]; then
    cargo_i=$i
  fi
done
print -r -- "path_ranks:$mise_i:$cargo_i:"
'
run_full_zsh_log "$full_home" full-login-shell "$zsh_bin" -l -c "$full_login_cmd"
full_interactive_cmd='
for c in ${=LIVE_COMMANDS}; do
  p=$(command -v "$c")
  printf "%s\t%s\n" "$c" "$p"
  case "$p" in "$LIVE_MISE_DATA"/installs/*) ;; *) exit 9 ;; esac
done
alias la
dupes=$(print -l -- $path | sort | uniq -d | wc -l | tr -d " ")
echo "path_dupes=$dupes"
print -r -- "starship_shell=${STARSHIP_SHELL:-}"
print -r -- "starship_hook=$(whence -w prompt_starship_precmd 2>/dev/null || true)"
case "$PROMPT" in
  *starship*) print -r -- "starship_prompt=yes" ;;
  *) print -r -- "starship_prompt=no" ;;
esac
i=0
mise_i=0
cargo_i=0
for dir in $path; do
  i=$((i + 1))
  print -r -- "PATH_ENTRY:$i:$dir"
  if [[ "$mise_i" == 0 ]]; then
    case "$dir" in
      "$LIVE_MISE_DATA"/*) mise_i=$i ;;
    esac
  fi
  if [[ "$cargo_i" == 0 && "$dir" == "$HOME/.cargo/bin" ]]; then
    cargo_i=$i
  fi
done
print -r -- "path_ranks:$mise_i:$cargo_i:"
cargo_path=$(command -v cargo 2>/dev/null || true)
rustc_path=$(command -v rustc 2>/dev/null || true)
print -r -- "cargo_path=$cargo_path"
print -r -- "rustc_path=$rustc_path"
if [[ -n "$cargo_path" ]]; then
  print -r -- "cargo_version=$(cargo --version 2>/dev/null | head -1)"
fi
if [[ -n "$rustc_path" ]]; then
  print -r -- "rustc_version=$(rustc --version 2>/dev/null | head -1)"
fi
print -r -- "rustup_which_cargo=$(rustup which cargo 2>/dev/null || true)"
print -r -- "rustup_which_rustc=$(rustup which rustc 2>/dev/null || true)"
'
run_full_zsh_log "$full_home" full-interactive-shell "$zsh_bin" -l -i -c "$full_interactive_cmd"
live_assert_exact_line "$evidence_dir/full-interactive-shell.log" "la='lsd -la'" "full la alias"
live_assert_exact_line "$evidence_dir/full-interactive-shell.log" "path_dupes=0" "interactive PATH duplicates"
live_assert_starship_initialized "$evidence_dir/full-interactive-shell.log"
live_assert_path_order "$evidence_dir/full-login-shell.log"
live_assert_path_order "$evidence_dir/full-interactive-shell.log"
live_assert_rustup_proxies "$evidence_dir/full-interactive-shell.log" "$full_home"

live_section "Installed project pin and missing project pin"
installed_project="$full_home/project-installed"
mkdir -p "$installed_project"
printf '[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n' > "$installed_project/mise.toml"
run_full "$mise_bin" -C "$installed_project" trust >/dev/null 2>&1 || true
run_full_log project-install "$mise_bin" -C "$installed_project" install
installs_snapshot() {
	find "$live_mise_data/installs" -type f -exec stat -f '%N\t%z\t%m' {} \; 2>/dev/null | sort
}
installs_snapshot > "$evidence_dir/installs-before-pin-shell.tsv"
mise_cache_snapshot > "$evidence_dir/mise-cache-before-pin-shell.tsv"
run_full_zsh_log "$full_home" installed-pin-shell "$zsh_bin" -l -i -c '
print -r -- "start_cwd=$PWD"
cd "$HOME/project-installed"
line=$(mise current 2>/dev/null | grep "^aqua:sharkdp/bat " || true)
print -r -- "bat_pin=${line##* }"
p=$(command -v bat)
print -r -- "bat_path=$p"
bat --version | head -1
'
live_assert_exact_line "$evidence_dir/installed-pin-shell.log" "start_cwd=$full_home" "installed-pin parent cwd"
live_assert_exact_line "$evidence_dir/installed-pin-shell.log" "bat_pin=0.25.0" "installed-pin recognition"
live_assert_contains "$evidence_dir/installed-pin-shell.log" "^bat_path=$full_data/mise/installs/.*/0\\.25\\.0/.*$" "installed-pin path"
live_assert_contains "$evidence_dir/installed-pin-shell.log" '^bat 0\.25\.0' "installed-pin version"
installs_snapshot > "$evidence_dir/installs-after-pin-shell.tsv"
diff -u "$evidence_dir/installs-before-pin-shell.tsv" "$evidence_dir/installs-after-pin-shell.tsv" || live_fail "installed-pin shell changed Mise installs"
mise_cache_snapshot > "$evidence_dir/mise-cache-after-pin-shell.tsv"
diff -u "$evidence_dir/mise-cache-before-pin-shell.tsv" "$evidence_dir/mise-cache-after-pin-shell.tsv" || live_fail "installed-pin shell changed Mise cache"

missing_project="$full_home/missing-pin"
mkdir -p "$missing_project"
printf '[tools]\n"aqua:starship/starship" = "1.0.0"\n' > "$missing_project/mise.toml"
missing_project_hash="$("$python_bin" -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$missing_project/mise.toml")"
installs_snapshot > "$evidence_dir/installs-before-missing-pin.tsv"
mise_cache_snapshot > "$evidence_dir/mise-cache-before-missing-pin.tsv"
missing_start="$(now_ms)"
if ! (cd "$full_home" && env -i "${full_env[@]}" HTTPS_PROXY=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9 \
	"$zsh_bin" -l -i -c '
	print -r -- "start_cwd=$PWD"
	cd "$HOME/missing-pin"
	print -r -- "starship_shell=${STARSHIP_SHELL:-}"
	line=$(mise current 2>/dev/null | grep "^aqua:starship/starship " || true)
	print -r -- "pin=${line##* }"
	print -r -- "starship_after=$(command -v starship 2>/dev/null || true)"
	print shell-ok
	') >"$evidence_dir/missing-pin-shell.log" 2>&1; then
	tail -120 "$evidence_dir/missing-pin-shell.log" >&2 || true
	live_fail "missing-pin shell failed"
fi
missing_end="$(now_ms)"
printf 'missing_pin_shell_ms=%s\n' "$((missing_end - missing_start))" >> "$evidence_dir/install-timings.log"
live_assert_exact_line "$evidence_dir/missing-pin-shell.log" "start_cwd=$full_home" "missing-pin parent cwd"
live_assert_exact_line "$evidence_dir/missing-pin-shell.log" "starship_shell=zsh" "missing-pin Starship initialization"
live_assert_exact_line "$evidence_dir/missing-pin-shell.log" "pin=1.0.0" "missing-pin recognition"
live_assert_exact_line "$evidence_dir/missing-pin-shell.log" "shell-ok" "missing-pin shell completion"
[[ ! -e "$live_mise_data/installs/aqua-starship-starship/1.0.0" ]] || live_fail "shell installed missing project pin"
[[ "$(ls -A "$missing_project")" == "mise.toml" ]] || live_fail "shell changed missing-pin project files"
live_assert_eq "$("$python_bin" -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$missing_project/mise.toml")" "$missing_project_hash" "missing-pin mise.toml hash"
starship_after_line="$(grep '^starship_after=' "$evidence_dir/missing-pin-shell.log" || true)"
case "$starship_after_line" in
	*1.0.0*) live_fail "missing project pin leaked into starship resolution" ;;
esac
installs_snapshot > "$evidence_dir/installs-after-missing-pin.tsv"
diff -u "$evidence_dir/installs-before-missing-pin.tsv" "$evidence_dir/installs-after-missing-pin.tsv" || live_fail "missing-pin shell changed Mise installs"
mise_cache_snapshot > "$evidence_dir/mise-cache-after-missing-pin.tsv"
diff -u "$evidence_dir/mise-cache-before-missing-pin.tsv" "$evidence_dir/mise-cache-after-missing-pin.tsv" || live_fail "missing-pin shell changed Mise download cache"
if grep -Eiq 'installing [0-9]+ tools?|installed [0-9]+ tools?|downloading|failed to download|error sending request|connection refused|dns error' "$evidence_dir/missing-pin-shell.log"; then
	live_fail "missing-pin shell produced download or install evidence"
fi

live_section "Two consecutive real update_tools runs with project pin active"
installs_snapshot > "$evidence_dir/installs-before-update-tools.tsv"
mise_cache_snapshot > "$evidence_dir/mise-cache-before-update-tools.tsv"
tools_snapshot "$evidence_dir/tools-before-update-tools.tsv"
installed_project_hash="$("$python_bin" -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$installed_project/mise.toml")"
: > "$evidence_dir/update-tools-timings.log"
run_update_tools_live() {
	local label="$1"
	local start end
	start="$(now_ms)"
	if ! (cd "$installed_project" && env -i "${full_env[@]}" "$zsh_bin" -l -i -c 'typeset -f update_tools >/dev/null || exit 97; update_tools') >"$evidence_dir/$label.log" 2>&1; then
		tail -120 "$evidence_dir/$label.log" >&2 || true
		live_fail "$label failed"
	fi
	end="$(now_ms)"
	printf '%s_ms=%s\n' "$label" "$((end - start))" >> "$evidence_dir/update-tools-timings.log"
	grep -q 'All tools are up to date' "$evidence_dir/$label.log" || live_fail "$label did not report up-to-date tools"
	if grep -Eq 'downloading|installed [1-9][0-9]* tools?|Upgraded [1-9]' "$evidence_dir/$label.log"; then
		live_fail "$label performed a download, install or upgrade"
	fi
}
run_update_tools_live update-tools-run1
tools_snapshot "$evidence_dir/tools-after-update-tools-run1.tsv"
diff -u "$evidence_dir/tools-before-update-tools.tsv" "$evidence_dir/tools-after-update-tools-run1.tsv" || live_fail "update_tools run 1 changed managed binaries"
mise_cache_snapshot > "$evidence_dir/mise-cache-after-update-tools-run1.tsv"
diff -u "$evidence_dir/mise-cache-before-update-tools.tsv" "$evidence_dir/mise-cache-after-update-tools-run1.tsv" || live_fail "update_tools run 1 changed Mise download cache"
run_update_tools_live update-tools-run2
tools_snapshot "$evidence_dir/tools-after-update-tools-run2.tsv"
diff -u "$evidence_dir/tools-after-update-tools-run1.tsv" "$evidence_dir/tools-after-update-tools-run2.tsv" || live_fail "update_tools run 2 changed managed binaries"
mise_cache_snapshot > "$evidence_dir/mise-cache-after-update-tools-run2.tsv"
diff -u "$evidence_dir/mise-cache-after-update-tools-run1.tsv" "$evidence_dir/mise-cache-after-update-tools-run2.tsv" || live_fail "update_tools run 2 changed Mise download cache"
installs_snapshot > "$evidence_dir/installs-after-update-tools.tsv"
diff -u "$evidence_dir/installs-before-update-tools.tsv" "$evidence_dir/installs-after-update-tools.tsv" || live_fail "update_tools changed Mise installs"
live_assert_eq "$("$python_bin" -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$installed_project/mise.toml")" "$installed_project_hash" "project pin file changed by update_tools"
live_section "Isolated single-tool upgrade fixture"
fixture="$tmp_root/upgrade-fixture"
mkdir -p "$fixture/repo/bin" "$fixture/repo/.config/mise/conf.d" "$fixture/config/mise/conf.d" "$fixture/data" "$fixture/cache" "$fixture/home" "$fixture/scratch" "$fixture/state"
cp "$checkout/bin/dotfiles-cli-install" "$checkout/bin/dotfiles-cli-update" "$checkout/bin/dotfiles-mise-lib.sh" "$fixture/repo/bin/"
chmod 755 "$fixture/repo/bin/dotfiles-cli-install" "$fixture/repo/bin/dotfiles-cli-update"
"$python_bin" - "$checkout/.config/mise/conf.d/00-dotfiles.toml" "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml" <<'PY'
from pathlib import Path
import json, sys, tomllib
source, destination = Path(sys.argv[1]), Path(sys.argv[2])
data = tomllib.loads(source.read_text())
data["tools"]["aqua:sharkdp/bat"] = "0.25.0"
lines = ["[tools]"]
for key, value in data["tools"].items():
    lines.append(f"{json.dumps(key)} = {json.dumps(value)}")
lines.append("")
lines.append("[settings]")
for key, value in data["settings"].items():
    if not isinstance(value, (str, bool, int, float)):
        raise SystemExit(f"unsupported fixture setting: {key}")
    lines.append(f"{key} = {json.dumps(value)}")
destination.write_text("\n".join(lines) + "\n")
PY
ln -s "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml" "$fixture/config/mise/conf.d/00-dotfiles.toml"
fixture_env=(
	"HOME=$fixture/home"
	"USER=$user_name"
	"LOGNAME=$user_name"
	"SHELL=/bin/bash"
	"PATH=$live_path"
	"TERM=xterm-256color"
	"LANG=en_US.UTF-8"
	"XDG_CONFIG_HOME=$fixture/config"
	"XDG_DATA_HOME=$fixture/data"
	"XDG_CACHE_HOME=$fixture/cache"
	"XDG_STATE_HOME=$fixture/state"
	"DOTFILES_MISE_BIN=$mise_bin"
)
fixture_ls_tsv="$fixture/tools.tsv"
fixture_executables_tsv="$fixture/tool-executables.tsv"
fixture_configured_file="$fixture/configured-tools.txt"
"$python_bin" - "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml" > "$fixture_configured_file" <<'PY'
import sys, tomllib
tools = tomllib.loads(open(sys.argv[1], encoding="utf-8").read())["tools"]
print("\n".join(sorted(tools)))
PY
refresh_fixture_ls() {
	env -i "${fixture_env[@]}" "$mise_bin" -C "$fixture/scratch" ls --global --json > "$fixture/ls.json"
	"$python_bin" - "$fixture/ls.json" "$fixture_configured_file" > "$fixture_ls_tsv" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
configured = {line.strip() for line in open(sys.argv[2], encoding="utf-8") if line.strip()}
active = {
    key
    for key, entries in data.items()
    if any(entry.get("installed") and entry.get("active", True) for entry in entries)
}
if active != configured:
    sys.stderr.write(f"fixture active tools {sorted(active)} != configured tools {sorted(configured)}\n")
    sys.exit(1)
for key in sorted(configured):
    for entry in data.get(key, []):
        if entry.get("installed") and entry.get("active", True):
            print(key, entry.get("version", ""), entry.get("install_path", ""), sep="\t")
PY
	: > "$fixture_executables_tsv"
	while IFS=$'\t' read -r key version _; do
		env -i "${fixture_env[@]}" "$mise_bin" -C "$fixture/scratch" bin-paths --json "$key@$version" > "$fixture/bin-paths.json"
		"$python_bin" - "$key" "$version" "$fixture/bin-paths.json" >> "$fixture_executables_tsv" <<'PY'
import json, sys
key, version, serialized = sys.argv[1:4]
entries = json.load(open(serialized, encoding="utf-8"))
if not entries:
    sys.stderr.write(f"no fixture executables for {key}@{version}\n")
    sys.exit(1)
for entry in entries:
    print(key, version, entry["name"], entry["path"], str(entry.get("symlink", False)).lower(), sep="\t")
PY
	done < "$fixture_ls_tsv"
}
fixture_snapshot() {
	local out="$1"
	refresh_fixture_ls
	: > "$out"
	while IFS=$'\t' read -r key version command path _; do
		local resolved hash mtime
		resolved="$(resolve_path "$path")"
		hash="$(shasum -a 256 "$resolved" | awk '{print $1}')"
		mtime="$(stat -f '%m' "$resolved")"
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$command" "$version" "$hash" "$mtime" "$resolved" "$key" >> "$out"
	done < "$fixture_executables_tsv"
}
fixture_start="$(now_ms)"
if ! env -i "${fixture_env[@]}" bash "$fixture/repo/bin/dotfiles-cli-install" > "$evidence_dir/fixture-install-old.log" 2>&1; then
	tail -120 "$evidence_dir/fixture-install-old.log" >&2 || true
	live_fail "isolated fixture install failed"
fi
fixture_snapshot "$evidence_dir/fixture-before-upgrade.tsv"
fixture_install_end="$(now_ms)"
fixture_project="$fixture/home/project-pinned"
mkdir -p "$fixture_project"
printf '[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n' > "$fixture_project/mise.toml"
env -i "${fixture_env[@]}" "$mise_bin" -C "$fixture_project" trust >/dev/null 2>&1 || true
env -i "${fixture_env[@]}" "$mise_bin" -C "$fixture_project" install > "$evidence_dir/fixture-project-install.log" 2>&1
fixture_project_hash="$("$python_bin" -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$fixture_project/mise.toml")"
global_bat_line="$(grep '^bat	' "$evidence_dir/tools-before-update-tools.tsv" || true)"
[[ -n "$global_bat_line" ]] || live_fail "missing main bat snapshot"
global_bat_version="$(printf '%s\n' "$global_bat_line" | cut -f2)"
global_bat_hash="$(printf '%s\n' "$global_bat_line" | cut -f3)"
cp "$checkout/.config/mise/conf.d/00-dotfiles.toml" "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml"
if ! env -i "${fixture_env[@]}" bash "$fixture/repo/bin/dotfiles-cli-update" > "$evidence_dir/fixture-upgrade.log" 2>&1; then
	tail -120 "$evidence_dir/fixture-upgrade.log" >&2 || true
	live_fail "isolated fixture upgrade failed"
fi
fixture_upgrade_end="$(now_ms)"
fixture_snapshot "$evidence_dir/fixture-after-upgrade.tsv"
before_changed="$(grep -v '^bat	' "$evidence_dir/fixture-before-upgrade.tsv" || true)"
after_changed="$(grep -v '^bat	' "$evidence_dir/fixture-after-upgrade.tsv" || true)"
live_assert_eq "$after_changed" "$before_changed" "fixture upgrade changed non-bat tools"
fixture_bat_line="$(grep '^bat	' "$evidence_dir/fixture-after-upgrade.tsv" || true)"
[[ -n "$fixture_bat_line" ]] || live_fail "fixture bat missing after upgrade"
live_assert_eq "$(printf '%s\n' "$fixture_bat_line" | cut -f2)" "$global_bat_version" "fixture bat version"
live_assert_eq "$(printf '%s\n' "$fixture_bat_line" | cut -f3)" "$global_bat_hash" "fixture bat hash"
grep -q 'Upgraded 1 tool' "$evidence_dir/fixture-upgrade.log" || live_fail "fixture upgrade log did not report one tool"
grep -q 'aqua:sharkdp/bat' "$evidence_dir/fixture-upgrade.log" || live_fail "fixture upgrade log did not name bat"
pinned_bat="$(env -i "${fixture_env[@]}" "$mise_bin" -C "$fixture_project" which bat)"
case "$pinned_bat" in
	*/0.25.0/*) ;;
	*) live_fail "fixture project did not resolve pinned bat 0.25.0: $pinned_bat" ;;
esac
"$pinned_bat" --version | head -1 > "$evidence_dir/fixture-pinned-bat-version.log"
live_assert_contains "$evidence_dir/fixture-pinned-bat-version.log" '^bat 0\.25\.0' "fixture project pinned bat works"
live_assert_eq "$("$python_bin" -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$fixture_project/mise.toml")" "$fixture_project_hash" "fixture pinned project file changed by upgrade"
printf 'fixture_old_install_ms=%s\nfixture_upgrade_ms=%s\n' "$((fixture_install_end - fixture_start))" "$((fixture_upgrade_end - fixture_install_end))" > "$evidence_dir/fixture-timings.log"

live_section "Retired rollback flag is rejected without changing state"
state_snapshot() {
	find "$full_state/dotfiles" -type f -exec shasum -a 256 {} \; | sort
}
state_snapshot > "$evidence_dir/state-before-retired-rollback.tsv"
rollback_status=0
run_full bash "$checkout/setup-config.sh" --rollback >"$evidence_dir/rollback-retired.log" 2>&1 || rollback_status=$?
[[ "$rollback_status" -ne 0 ]] || live_fail "retired rollback flag unexpectedly succeeded"
grep -q 'retired' "$evidence_dir/rollback-retired.log" || live_fail "retired rollback rejection did not explain retirement"
state_snapshot > "$evidence_dir/state-after-retired-rollback.tsv"
diff -u "$evidence_dir/state-before-retired-rollback.tsv" "$evidence_dir/state-after-retired-rollback.tsv" || live_fail "retired rollback changed state"
assert_link_target "$full_home/.zshrc" "$checkout/.zshrc"
assert_link_target "$full_config/mise/conf.d/00-dotfiles.toml" "$checkout/.config/mise/conf.d/00-dotfiles.toml"
live_assert_eq "$(cat "$unrelated_file")" "keep unrelated" "unrelated config preserved"
live_assert_eq "$(shasum -a 256 "$cargo_bin/rustup" | awk '{print $1}')" "$cargo_hash_before" "Cargo preserved"
[[ -L "$cargo_bin/cargo" && -L "$cargo_bin/rustc" ]] || live_fail "Cargo proxies were removed"

live_section "macOS ARM64 live test summary"
printf 'Host: %s %s\n' "$(uname -s)" "$(uname -m)"
printf 'Mise: %s\n' "$mise_version_output"
printf 'Version: %s\n' "$("$python_bin" --version 2>&1)"
printf 'zsh: %s\n' "$("$zsh_bin" --version)"
printf 'Managed tools:\n'
cat "$evidence_dir/full-tools-versions.log"
printf 'Install and update timings:\n'
cat "$evidence_dir/install-timings.log"
cat "$evidence_dir/update-tools-timings.log"
cat "$evidence_dir/fixture-timings.log"
printf 'Exclusion: the native macOS harness runs real setup-config twice, Mise downloads and configured native ARM64 tools with executable resolution and normal shim creation, shell startup, two real update_tools runs, an isolated one-tool upgrade with a project pinned to the previous version, and retired rollback rejection in isolated HOME/XDG directories; it does not run Homebrew/apt bootstrap, login-shell changes, font installs or system package upgrades.\n' > "$evidence_dir/exclusions.log"
printf 'Exclusions:\n'
cat "$evidence_dir/exclusions.log"
printf 'Evidence directory: %s\n' "$evidence_dir"
printf 'ALL MACOS ARM64 LIVE CHECKS PASSED\n'
