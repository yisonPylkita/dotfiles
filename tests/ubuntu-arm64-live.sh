#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2016,SC2024,SC2337
set -euo pipefail

script_dir="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/live-common.sh
source "$script_dir/live-common.sh"

staging="${1:-/tmp/dotfiles}"
evidence="/tmp/dotfiles-live-evidence"
standard_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
expected_signer_sha="91c72340c5cc84ae2ba98c1070083feacf789b0a4a3d34b2416147769e475d96"

fail() {
	live_fail "$@"
}

section() {
	live_section "$@"
}

assert_eq() {
	live_assert_eq "$@"
}

user_path() {
	local home="$1"
	printf '%s\n' "$home/.cargo/bin:$home/.local/bin:$standard_path"
}

user_out() {
	local user="$1"
	local home="$2"
	shift 2
	sudo -u "$user" -H env -i HOME="$home" USER="$user" LOGNAME="$user" \
		SHELL=/bin/bash PATH="$(user_path "$home")" TERM=xterm-256color LANG=en_US.UTF-8 "$@"
}

run_user_log() {
	local user="$1"
	local home="$2"
	local label="$3"
	shift 3
	local log="$evidence/$label.log"
	if sudo -u "$user" -H env -i HOME="$home" USER="$user" LOGNAME="$user" \
		SHELL=/bin/bash PATH="$(user_path "$home")" TERM=xterm-256color LANG=en_US.UTF-8 "$@" \
		>"$log" 2>&1; then
		return 0
	fi
	tail -120 "$log" >&2 || true
	fail "$label exited nonzero"
}

run_user_cwd_zsh_log() {
	local cwd="$1"
	local user="$2"
	local home="$3"
	local label="$4"
	shift 4
	local log="$evidence/$label.log"
	if (cd "$cwd" && sudo -u "$user" -H env -i HOME="$home" USER="$user" LOGNAME="$user" \
		SHELL=/bin/zsh PATH="$(user_path "$home")" TERM=xterm-256color LANG=en_US.UTF-8 "$@") \
		>"$log" 2>&1; then
		return 0
	fi
	tail -120 "$log" >&2 || true
	fail "$label exited nonzero"
}

configured_hash() {
	sha256sum "$1" | awk '{print $1}'
}

mise_which_user() {
	local user="$1"
	local home="$2"
	local bin="$3"
	user_out "$user" "$home" /usr/bin/mise which "$bin"
}

write_tools_tsv() {
	local user="$1"
	local home="$2"
	local ls_json="$3"
	local ls_tsv="$4"
	local executables_tsv="$5"
	user_out "$user" "$home" /usr/bin/mise ls --global --json > "$ls_json"
	python3 - "$ls_json" "$configured_tools_file" > "$ls_tsv" <<'PY'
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
	: > "$executables_tsv"
	while IFS=$'\t' read -r key version _; do
		user_out "$user" "$home" /usr/bin/mise bin-paths --json "$key@$version" > "${ls_json}.bin-paths.json"
		python3 - "$key" "$version" "${ls_json}.bin-paths.json" >> "$executables_tsv" <<'PY'
import json, sys
key, version, serialized = sys.argv[1:4]
entries = json.load(open(serialized, encoding="utf-8"))
if not entries:
    sys.stderr.write(f"no executables for {key}@{version}\n")
    sys.exit(1)
for entry in entries:
    print(key, version, entry["name"], entry["path"], str(entry.get("symlink", False)).lower(), sep="\t")
PY
	done < "$ls_tsv"
}

tools_snapshot() {
	local user="$1"
	local home="$2"
	local key version command path resolved hash mtime
	write_tools_tsv "$user" "$home" "$evidence/mise-ls.json" "$evidence/mise-ls.tsv" "$evidence/tool-executables.tsv"
	while IFS=$'\t' read -r key version command path _; do
		resolved="$(readlink -f "$path")"
		hash="$(sha256sum "$resolved" | awk '{print $1}')"
		mtime="$(stat -c %Y "$resolved")"
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$command" "$version" "$hash" "$mtime" "$resolved" "$key"
	done < "$evidence/tool-executables.tsv"
}

installs_snapshot() {
	local root="$1"
	find "$root" -type f -printf '%p\t%s\t%T@\n' 2>/dev/null | sort
}

mise_cache_snapshot() {
	local home="$1"
	local base
	for base in "$home/.cache/mise" "$home/.local/share/mise/downloads"; do
		if [[ -d "$base" ]]; then
			find "$base" -type f ! -path '*/lockfiles/*' -printf '%p\t%s\t%T@\n'
		fi
	done | sort
}

[[ "${DOTFILES_LIVE_DISPOSABLE:-}" == "1" ]] || \
	fail "refusing to run outside a disposable guest; set DOTFILES_LIVE_DISPOSABLE=1"
[[ "$(id -u)" == 0 ]] || fail "run as root inside the disposable Ubuntu guest"
[[ -f /etc/os-release ]] || fail "missing /etc/os-release"
. /etc/os-release
[[ "${ID:-}" == "ubuntu" ]] || fail "expected Ubuntu, found ${ID:-unknown}"
[[ "${VERSION_ID:-}" == "26.04" ]] || fail "expected Ubuntu 26.04, found ${VERSION_ID:-unknown}"
assert_eq "$(uname -m)" "aarch64" "architecture"
assert_eq "$(dpkg --print-architecture)" "arm64" "dpkg architecture"
[[ -d "$staging" ]] || fail "staging checkout is missing: $staging"

rm -rf "$evidence"
mkdir -p "$evidence"
configured_tools_file="$evidence/configured-tools.txt"
python3 - "$staging/.config/mise/conf.d/00-dotfiles.toml" > "$configured_tools_file" <<'PY'
import sys, tomllib
tools = tomllib.loads(open(sys.argv[1], encoding="utf-8").read())["tools"]
if not tools:
    raise SystemExit("no tools configured")
print("\n".join(sorted(tools)))
PY

section "Installing guest prerequisites"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
	python3 python3-venv python3-pip shellcheck file locales ca-certificates git curl \
	>"$evidence/apt-prerequisites.log" 2>&1
locale-gen en_US.UTF-8 >/dev/null 2>&1 || true

section "Checking clean guest preconditions"
if command -v mise >/dev/null 2>&1; then
	fail "mise was preinstalled on the guest"
fi
if dpkg-query -W mise >/dev/null 2>&1; then
	fail "mise package was preinstalled on the guest"
fi

section "Creating ordinary non-root test accounts"
for user in dotmin dotfull; do
	if id "$user" >/dev/null 2>&1; then
		fail "refusing to reuse or delete existing user in disposable guest: $user"
	fi
	if [[ -e "/home/$user" ]]; then
		fail "refusing to reuse existing home directory in disposable guest: /home/$user"
	fi
done
if [[ -e /etc/sudoers.d/dotfiles-live-test ]]; then
	fail "refusing to overwrite existing sudoers test file"
fi
for user in dotmin dotfull; do
	useradd -m -s /bin/bash "$user"
done
printf 'dotmin ALL=(ALL) NOPASSWD:ALL\ndotfull ALL=(ALL) NOPASSWD:ALL\n' \
	> /etc/sudoers.d/dotfiles-live-test
chmod 440 /etc/sudoers.d/dotfiles-live-test
for user in dotmin dotfull; do
	rm -rf "/home/$user/dotfiles"
	cp -a "$staging" "/home/$user/dotfiles"
	rm -f "/home/$user/dotfiles"/._* 2>/dev/null || true
	chown -R "$user:$user" "/home/$user/dotfiles"
done

section "Minimal profile first run"
run_user_log dotmin /home/dotmin min-first bash -c \
	'cd /home/dotmin/dotfiles && bash ./new.bash'
for file in .zshrc .zshenv .zprofile; do
	[[ -L "/home/dotmin/$file" ]] || fail "minimal link missing: $file"
	assert_eq "$(readlink "/home/dotmin/$file")" "/home/dotmin/dotfiles/$file" "minimal link target"
done
for file in .zsh_local .zshenv_local .config/dotfiles/setup.local.bash; do
	[[ -f "/home/dotmin/$file" && ! -L "/home/dotmin/$file" ]] || fail "minimal private file missing: $file"
done
[[ ! -e /home/dotmin/.config/mise ]] || fail "minimal profile linked Mise configuration"
assert_eq "$(cat /home/dotmin/.local/state/dotfiles/profile)" "minimal" "minimal profile marker"
for file in dotfiles-cli-install dotfiles-cli-update dotfiles-rustup-update dotfiles-rust-update; do
	[[ ! -e "/home/dotmin/.local/bin/$file" ]] || fail "minimal profile linked $file"
done
[[ ! -e /home/dotmin/.vimrc ]] || fail "minimal profile linked editor config"
[[ ! -e /home/dotmin/.local/share/mise ]] || fail "minimal profile installed Mise state"
if command -v mise >/dev/null 2>&1; then
	fail "minimal profile installed mise"
fi
run_user_cwd_zsh_log /home/dotmin dotmin /home/dotmin min-shell-first zsh -l -i -c \
	'alias la; command -v mise >/dev/null 2>&1 && exit 9 || true; update_tools; echo tools=$?; update_rust; echo rust=$?'
live_assert_exact_line "$evidence/min-shell-first.log" "la='ls -la'" "minimal la alias"
live_assert_exact_line "$evidence/min-shell-first.log" "tools=0" "minimal update_tools"
live_assert_exact_line "$evidence/min-shell-first.log" "rust=0" "minimal update_rust"

section "Minimal profile second run repairs links"
rm -f /home/dotmin/.zshrc
printf 'minimal drift\n' > /home/dotmin/.zshrc
chown dotmin:dotmin /home/dotmin/.zshrc
run_user_log dotmin /home/dotmin min-second bash -c \
	'cd /home/dotmin/dotfiles && bash ./new.bash'
[[ -L /home/dotmin/.zshrc ]] || fail "second minimal run did not restore .zshrc link"
backup_file="$(find /home/dotmin/.local/state/dotfiles -path '*/originals/home/dotmin/.zshrc' -type f | head -1 || true)"
[[ -n "$backup_file" && "$(cat "$backup_file")" == "minimal drift" ]] || fail "minimal drift backup missing"
[[ ! -e /home/dotmin/.config/mise ]] || fail "second minimal run linked Mise configuration"
run_user_cwd_zsh_log /home/dotmin dotmin /home/dotmin min-shell-second zsh -l -i -c \
	'alias la; update_tools; echo tools=$?; update_rust; echo rust=$?'
live_assert_exact_line "$evidence/min-shell-second.log" "la='ls -la'" "second minimal la alias"
live_assert_exact_line "$evidence/min-shell-second.log" "tools=0" "second minimal update_tools"
live_assert_exact_line "$evidence/min-shell-second.log" "rust=0" "second minimal update_rust"

section "Preparing narrowly scoped OpenCode CLI fixture"
printf 'Live test exclusion: OpenCode CLI mcp list/debug config returns HTTP 500 in the current npm release; the unrelated OpenCode command is fixture-isolated.\n' >> "$evidence/exclusions.log"
mkdir -p /home/dotfull/.cargo/bin
cat > /home/dotfull/.cargo/bin/opencode <<'EOF'
#!/bin/sh
state="$HOME/.local/state/dotfiles-live-opencode"
case "$1 $2" in
	"mcp list")
		if [ -f "$state" ]; then printf 'chrome-devtools connected\n'; else printf 'No MCP servers configured\n'; fi
		;;
	"mcp add")
		mkdir -p "$(dirname "$state")"
		printf 'chrome-devtools\n' > "$state"
		mkdir -p "$HOME/.config/opencode"
		printf '{"mcp":{"servers":{"chrome-devtools":{"type":"local","command":["/home/dotfull/dotfiles/bin/ai-chrome","mcp"]}}}}\n' > "$HOME/.config/opencode/opencode.json"
		;;
	"debug config")
		if [ -f "$state" ]; then printf '[{"type":"document","info":{"mcp":{"servers":{"chrome-devtools":{"type":"local"}}}}}]\n'; else printf '[]\n'; fi
		;;
	*)
		;;
esac
exit 0
EOF
chmod 755 /home/dotfull/.cargo/bin/opencode
chown -R dotfull:dotfull /home/dotfull/.cargo

section "Full profile first run"
run_user_log dotfull /home/dotfull full-first bash -c \
	'cd /home/dotfull/dotfiles && bash ./new.bash --gui'
assert_eq "$(cat /home/dotfull/.local/state/dotfiles/profile)" "full" "full profile marker"

section "Verifying Mise installation, links and configuration"
[[ -x /usr/bin/mise ]] || fail "/usr/bin/mise is missing after full setup"
dpkg-query -W -f='${Status}\n' mise | grep -q 'install ok installed' || fail "mise apt package missing"
apt-cache policy mise | grep -q 'mise.jdx.dev/deb' || fail "mise package did not come from mise.jdx.dev/deb"
[[ -f /etc/apt/keyrings/mise-archive-keyring.asc ]] || fail "Mise APT keyring missing"
assert_eq "$(configured_hash /etc/apt/keyrings/mise-archive-keyring.asc)" "$expected_signer_sha" "Mise keyring checksum"
grep -Fqx 'deb [signed-by=/etc/apt/keyrings/mise-archive-keyring.asc] https://mise.jdx.dev/deb stable main' \
	/etc/apt/sources.list.d/mise.list || fail "Mise APT source is wrong"
for file in .zshrc .zshenv .zprofile .config/mise/conf.d/00-dotfiles.toml; do
	[[ -L "/home/dotfull/$file" ]] || fail "full link missing: $file"
	assert_eq "$(readlink "/home/dotfull/$file")" "/home/dotfull/dotfiles/$file" "full link target"
done
for file in dotfiles-cli-install dotfiles-cli-update dotfiles-rustup-update dotfiles-rust-update rustup-report; do
	[[ -L "/home/dotfull/.local/bin/$file" ]] || fail "full link missing: $file"
	assert_eq "$(readlink "/home/dotfull/.local/bin/$file")" "/home/dotfull/dotfiles/bin/$file" "full link target"
done
[[ ! -e /home/dotfull/.local/bin/cargo-binstall-latest ]] || fail "obsolete cargo-binstall-latest link exists"
user_out dotfull /home/dotfull /usr/bin/mise config ls > "$evidence/mise-config-ls.log"
grep -q '00-dotfiles.toml' "$evidence/mise-config-ls.log" || fail "Mise did not load dotfiles fragment"
assert_eq "$(user_out dotfull /home/dotfull /usr/bin/mise settings get jobs | tr -d '\"')" "8" "jobs setting"
assert_eq "$(user_out dotfull /home/dotfull /usr/bin/mise settings get fetch_remote_versions_cache | tr -d '\"')" "1h" "cache setting"
assert_eq "$(user_out dotfull /home/dotfull /usr/bin/mise settings get minimum_release_age | tr -d '\"')" "24h" "release age setting"

section "Verifying configured managed tools, architecture and shell startup"
write_tools_tsv dotfull /home/dotfull "$evidence/mise-ls.json" "$evidence/mise-ls.tsv" "$evidence/tool-executables.tsv"
[[ -s "$evidence/tool-executables.tsv" ]] || fail "no configured Mise tool executables found"
: > "$evidence/full-tools-paths.log"
: > "$evidence/full-tools-versions.log"
: > "$evidence/full-tool-commands.log"
while IFS=$'\t' read -r key version command path _; do
	resolved="$(readlink -f "$path")"
	case "$resolved" in /home/dotfull/.local/share/mise/installs/*) ;; *) fail "$command from $key did not resolve through Mise: $path -> $resolved" ;; esac
	[[ -x "$resolved" ]] || fail "$command is not executable: $resolved"
	file "$resolved" | grep -q 'ARM aarch64' || fail "$command is not native ARM64: $(file "$resolved")"
	printf '%s\t%s\t%s\t%s\t%s\n' "$key" "$version" "$command" "$path" "$resolved" >> "$evidence/full-tools-paths.log"
	printf '%s\t%s\n' "$key" "$command" >> "$evidence/full-tool-commands.log"
	"$resolved" --version 2>&1 | head -1 >> "$evidence/full-tools-versions.log" || true
	shim="/home/dotfull/.local/share/mise/shims/$command"
	[[ -L "$shim" ]] || fail "Mise shim missing for $command after normal install"
	assert_eq "$(readlink -f "$shim")" "/usr/bin/mise" "shim target for $command"
done < "$evidence/tool-executables.tsv"
awk -F '\t' '$1 == "aqua:BurntSushi/ripgrep" && $3 == "rg" { found = 1 } END { exit !found }' "$evidence/tool-executables.tsv" || \
	fail "ripgrep did not resolve to an executable named rg"
grep -q '^ripgrep [0-9]' "$evidence/full-tools-versions.log" || fail "rg command is not ripgrep"
configured_commands_file="/home/dotfull/live-commands"
user_out dotfull /home/dotfull /usr/bin/mise bin-paths --bin-names | sort -u > "$configured_commands_file"
chown dotfull:dotfull "$configured_commands_file"
[[ -s "$configured_commands_file" ]] || fail "no configured commands found"

full_login_cmd='
while IFS= read -r c; do
  p=$(command -v "$c")
  printf "%s\t%s\n" "$c" "$p"
  case "$p" in /home/dotfull/.local/share/mise/shims/*) ;; *) exit 9 ;; esac
done < "$HOME/live-commands"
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
      "$HOME"/.local/share/mise/*) mise_i=$i ;;
    esac
  fi
  if [[ "$cargo_i" == 0 && "$dir" == "$HOME/.cargo/bin" ]]; then
    cargo_i=$i
  fi
done
print -r -- "path_ranks:$mise_i:$cargo_i:"
'
run_user_cwd_zsh_log /home/dotfull dotfull /home/dotfull full-login-shell zsh -l -c "$full_login_cmd"
full_interactive_cmd='
while IFS= read -r c; do
  p=$(command -v "$c")
  printf "%s\t%s\n" "$c" "$p"
  case "$p" in /home/dotfull/.local/share/mise/installs/*) ;; *) exit 9 ;; esac
done < "$HOME/live-commands"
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
      "$HOME"/.local/share/mise/*) mise_i=$i ;;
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
run_user_cwd_zsh_log /home/dotfull dotfull /home/dotfull full-interactive-shell zsh -l -i -c "$full_interactive_cmd"
live_assert_exact_line "$evidence/full-interactive-shell.log" "la='lsd -la'" "full la alias"
live_assert_exact_line "$evidence/full-interactive-shell.log" "path_dupes=0" "interactive PATH duplicates"
live_assert_starship_initialized "$evidence/full-interactive-shell.log"
live_assert_path_order "$evidence/full-login-shell.log"
live_assert_path_order "$evidence/full-interactive-shell.log"
live_assert_rustup_proxies "$evidence/full-interactive-shell.log" /home/dotfull

section "Project missing pin is recognized without startup download"
mkdir -p /home/dotfull/missing-pin
printf '[tools]\n"aqua:starship/starship" = "1.0.0"\n' > /home/dotfull/missing-pin/mise.toml
chown -R dotfull:dotfull /home/dotfull/missing-pin
missing_project_before="$(sha256sum /home/dotfull/missing-pin/mise.toml)"
installs_snapshot /home/dotfull/.local/share/mise/installs > "$evidence/installs-before-missing-pin.tsv"
mise_cache_snapshot /home/dotfull > "$evidence/mise-cache-before-missing-pin.tsv"
start_ns="$(date +%s%N)"
if ! (cd /home/dotfull && sudo -u dotfull -H env -i HOME=/home/dotfull USER=dotfull LOGNAME=dotfull \
	SHELL=/bin/zsh PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 \
	HTTPS_PROXY=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9 \
	zsh -l -i -c '
		print -r -- "start_cwd=$PWD"
		cd /home/dotfull/missing-pin
		print -r -- "starship_shell=${STARSHIP_SHELL:-}"
		line=$(mise current 2>/dev/null | grep "^aqua:starship/starship " || true)
		print -r -- "pin=${line##* }"
		print -r -- "starship_after=$(command -v starship 2>/dev/null || true)"
		print shell-ok
	') >"$evidence/missing-pin-shell.log" 2>&1; then
	cat "$evidence/missing-pin-shell.log" >&2
	fail "shell in missing-pin project failed"
fi
end_ns="$(date +%s%N)"
printf 'missing_pin_shell_ms=%s\n' "$(( (end_ns - start_ns) / 1000000 ))" >> "$evidence/missing-pin-shell.log"
live_assert_exact_line "$evidence/missing-pin-shell.log" "start_cwd=/home/dotfull" "missing-pin parent cwd"
live_assert_exact_line "$evidence/missing-pin-shell.log" "starship_shell=zsh" "missing-pin Starship initialization"
live_assert_exact_line "$evidence/missing-pin-shell.log" "pin=1.0.0" "missing-pin recognition"
live_assert_exact_line "$evidence/missing-pin-shell.log" "shell-ok" "missing-pin shell completion"
[[ ! -e /home/dotfull/.local/share/mise/installs/aqua-starship-starship/1.0.0 ]] || fail "shell installed missing project pin"
[[ "$(ls -A /home/dotfull/missing-pin)" == "mise.toml" ]] || fail "shell changed missing-pin project files"
assert_eq "$(sha256sum /home/dotfull/missing-pin/mise.toml)" "$missing_project_before" "missing-pin mise.toml changed"
if grep '^starship_after=' "$evidence/missing-pin-shell.log" | grep -q '1\.0\.0'; then
	fail "missing project pin leaked into starship resolution"
fi
installs_snapshot /home/dotfull/.local/share/mise/installs > "$evidence/installs-after-missing-pin.tsv"
diff -u "$evidence/installs-before-missing-pin.tsv" "$evidence/installs-after-missing-pin.tsv" || fail "shell startup changed Mise installs"
mise_cache_snapshot /home/dotfull > "$evidence/mise-cache-after-missing-pin.tsv"
diff -u "$evidence/mise-cache-before-missing-pin.tsv" "$evidence/mise-cache-after-missing-pin.tsv" || fail "shell startup changed Mise download cache"
if grep -Eiq 'installing [0-9]+ tools?|installed [0-9]+ tools?|downloading|failed to download|error sending request|connection refused|dns error' "$evidence/missing-pin-shell.log"; then
	fail "shell startup produced download or install evidence for missing project pin"
fi

section "Legacy Cargo copies stay preserved and Mise wins"
while IFS= read -r tool; do
	printf '#!/bin/sh\necho legacy-%s\n' "$tool" > "/home/dotfull/.cargo/bin/$tool"
	chmod 755 "/home/dotfull/.cargo/bin/$tool"
	chown dotfull:dotfull "/home/dotfull/.cargo/bin/$tool"
done < "$configured_commands_file"
if ! (cd /home/dotfull && sudo -u dotfull -H env -i HOME=/home/dotfull USER=dotfull LOGNAME=dotfull \
	SHELL=/bin/zsh PATH="/home/dotfull/.cargo/bin:$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 \
	zsh -l -i -c 'while IFS= read -r c; do p=$(command -v "$c"); case "$p" in /home/dotfull/.local/share/mise/installs/*) ;; *) echo "BADPATH $c $p"; exit 9 ;; esac; done < "$HOME/live-commands"; while IFS= read -r c; do out=$("$c" --version 2>&1 | head -1); case "$out" in legacy-*) echo "LEGACY $c $out"; exit 9 ;; esac; done < "$HOME/live-commands"; echo legacy-shell-ok') \
	>"$evidence/legacy-shell.log" 2>&1; then
	cat "$evidence/legacy-shell.log" >&2
	fail "Mise did not win over legacy Cargo copies in interactive shell"
fi
live_assert_exact_line "$evidence/legacy-shell.log" "legacy-shell-ok" "legacy shell check"
if ! (cd /home/dotfull && sudo -u dotfull -H env -i HOME=/home/dotfull USER=dotfull LOGNAME=dotfull \
	SHELL=/bin/zsh PATH="/home/dotfull/.cargo/bin:$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 \
	zsh -l -c 'while IFS= read -r c; do p=$(command -v "$c"); case "$p" in /home/dotfull/.local/share/mise/shims/*) ;; *) echo "BADPATH $c $p"; exit 9 ;; esac; done < "$HOME/live-commands"; echo legacy-login-ok') \
	>"$evidence/legacy-login-shell.log" 2>&1; then
	cat "$evidence/legacy-login-shell.log" >&2
	fail "Mise did not win over legacy Cargo copies in login shell"
fi
live_assert_exact_line "$evidence/legacy-login-shell.log" "legacy-login-ok" "legacy login shell check"
legacy_first="$(head -1 "$configured_commands_file")"
[[ -f "/home/dotfull/.cargo/bin/$legacy_first" ]] || fail "legacy Cargo binary was removed"

section "Project override and update isolation"
mkdir -p /home/dotfull/project-old
cat > /home/dotfull/project-old/mise.toml <<'EOF'
[tools]
"aqua:sharkdp/bat" = "0.25.0"
EOF
printf '[toolchain]\nchannel = "pinned-project"\n' > /home/dotfull/project-old/rust-toolchain.toml
chown -R dotfull:dotfull /home/dotfull/project-old
run_user_log dotfull /home/dotfull project-install bash -c \
	'cd /home/dotfull/project-old && /usr/bin/mise install'
project_bat="$(user_out dotfull /home/dotfull bash -c 'cd /home/dotfull/project-old && /usr/bin/mise which bat')"
case "$project_bat" in */0.25.0/*) ;; *) fail "project did not pin bat 0.25.0: $project_bat" ;; esac
installs_snapshot /home/dotfull/.local/share/mise/installs > "$evidence/installs-before-installed-pin-shell.tsv"
if ! (cd /home/dotfull && sudo -u dotfull -H env -i HOME=/home/dotfull USER=dotfull LOGNAME=dotfull \
	SHELL=/bin/zsh PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 \
	zsh -l -i -c '
		print -r -- "start_cwd=$PWD"
		cd /home/dotfull/project-old
		line=$(mise current 2>/dev/null | grep "^aqua:sharkdp/bat " || true)
		print -r -- "bat_pin=${line##* }"
		p=$(command -v bat)
		print -r -- "bat_path=$p"
		bat --version | head -1
	') >"$evidence/project-shell-override.log" 2>&1; then
	cat "$evidence/project-shell-override.log" >&2
	fail "project shell override failed"
fi
live_assert_exact_line "$evidence/project-shell-override.log" "start_cwd=/home/dotfull" "installed-pin parent cwd"
live_assert_exact_line "$evidence/project-shell-override.log" "bat_pin=0.25.0" "installed project pin recognition"
live_assert_contains "$evidence/project-shell-override.log" '^bat_path=/home/dotfull/\.local/share/mise/installs/.*/0\.25\.0/.*$' "project shell pinned bat path"
live_assert_contains "$evidence/project-shell-override.log" '^bat 0\.25\.0' "project bat version"
installs_snapshot /home/dotfull/.local/share/mise/installs > "$evidence/installs-after-installed-pin-shell.tsv"
diff -u "$evidence/installs-before-installed-pin-shell.tsv" "$evidence/installs-after-installed-pin-shell.tsv" || fail "installed-pin shell startup changed Mise installs"
find /home/dotfull/project-old -maxdepth 1 -type f -print0 | sort -z | xargs -0 sha256sum > "$evidence/project-files-before-update.tsv"
installs_snapshot /home/dotfull/.local/share/mise/installs > "$evidence/installs-before-update.tsv"
start_ns="$(date +%s%N)"
run_user_log dotfull /home/dotfull project-update-dry bash -c \
	'cd /home/dotfull/project-old && /home/dotfull/.local/bin/dotfiles-cli-update --dry-run'
end_ns="$(date +%s%N)"
printf 'project_dry_run_ms=%s\n' "$(( (end_ns - start_ns) / 1000000 ))"
start_ns="$(date +%s%N)"
run_user_log dotfull /home/dotfull project-update-real bash -c \
	'cd /home/dotfull/project-old && /home/dotfull/.local/bin/dotfiles-cli-update'
end_ns="$(date +%s%N)"
printf 'project_real_update_ms=%s\n' "$(( (end_ns - start_ns) / 1000000 ))"
find /home/dotfull/project-old -maxdepth 1 -type f -print0 | sort -z | xargs -0 sha256sum > "$evidence/project-files-after-update.tsv"
diff -u "$evidence/project-files-before-update.tsv" "$evidence/project-files-after-update.tsv" || fail "update_tools changed project files"
installs_snapshot /home/dotfull/.local/share/mise/installs > "$evidence/installs-after-update.tsv"
diff -u "$evidence/installs-before-update.tsv" "$evidence/installs-after-update.tsv" || fail "update_tools changed unrelated installations"

section "Rust stable update leaves other toolchains and project pins intact"
run_user_log dotfull /home/dotfull rust-install-extra bash -c \
	'rustup toolchain install beta --profile minimal --no-self-update >/dev/null && rustup toolchain install nightly --profile minimal --no-self-update >/dev/null'
rustup_toolchain_list_before="$(user_out dotfull /home/dotfull bash -c 'rustup toolchain list')"
beta_dir="/home/dotfull/.rustup/toolchains/beta-$(user_out dotfull /home/dotfull bash -c 'rustc +beta -vV' | awk '/^host:/ {print $2}')"
nightly_dir="/home/dotfull/.rustup/toolchains/nightly-$(user_out dotfull /home/dotfull bash -c 'rustc +nightly -vV' | awk '/^host:/ {print $2}')"
find "$beta_dir" "$nightly_dir" -type f -printf '%p\t%s\t%T@\n' | sort > "$evidence/rust-extra-before.tsv"
project_before="$(find /home/dotfull/project-old -maxdepth 1 -type f -print0 | sort -z | xargs -0 sha256sum)"
if ! sudo -u dotfull -H env -i HOME=/home/dotfull USER=dotfull LOGNAME=dotfull \
	SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 \
	CARGO_HOME=/tmp/bogus-cargo RUSTUP_HOME=/tmp/bogus-rustup RUSTUP_TOOLCHAIN=pinned-project \
	/home/dotfull/.local/bin/dotfiles-rustup-update > "$evidence/rust-update.log" 2>&1; then
	cat "$evidence/rust-update.log" >&2
	fail "dotfiles-rustup-update failed"
fi
rustup_toolchain_list_after="$(user_out dotfull /home/dotfull bash -c 'rustup toolchain list')"
printf '%s\n' "$rustup_toolchain_list_before" | grep -q '^stable' || fail "stable toolchain missing before update"
printf '%s\n' "$rustup_toolchain_list_before" | grep -q '^beta' || fail "beta toolchain missing before update"
printf '%s\n' "$rustup_toolchain_list_before" | grep -q '^nightly' || fail "nightly toolchain missing before update"
printf '%s\n' "$rustup_toolchain_list_after" | grep -q '^stable' || fail "stable toolchain missing after update"
printf '%s\n' "$rustup_toolchain_list_after" | grep -q '^beta' || fail "beta toolchain removed by update"
printf '%s\n' "$rustup_toolchain_list_after" | grep -q '^nightly' || fail "nightly toolchain removed by update"
find "$beta_dir" "$nightly_dir" -type f -printf '%p\t%s\t%T@\n' | sort > "$evidence/rust-extra-after.tsv"
diff -u "$evidence/rust-extra-before.tsv" "$evidence/rust-extra-after.tsv" || fail "rustup update changed beta or nightly toolchains"
project_after="$(find /home/dotfull/project-old -maxdepth 1 -type f -print0 | sort -z | xargs -0 sha256sum)"
assert_eq "$project_after" "$project_before" "project files changed by rust update"

section "Fast repeat CLI updates"
tools_snapshot dotfull /home/dotfull > "$evidence/tools-before-updates.tsv"
mise_cache_snapshot /home/dotfull > "$evidence/mise-cache-before-updates.tsv"
start_ns="$(date +%s%N)"
run_user_log dotfull /home/dotfull update-dry bash -c '/home/dotfull/.local/bin/dotfiles-cli-update --dry-run'
end_ns="$(date +%s%N)"
dry_ms="$(( (end_ns - start_ns) / 1000000 ))"
start_ns="$(date +%s%N)"
run_user_log dotfull /home/dotfull update-first bash -c '/home/dotfull/.local/bin/dotfiles-cli-update'
end_ns="$(date +%s%N)"
first_ms="$(( (end_ns - start_ns) / 1000000 ))"
start_ns="$(date +%s%N)"
run_user_log dotfull /home/dotfull update-second bash -c '/home/dotfull/.local/bin/dotfiles-cli-update'
end_ns="$(date +%s%N)"
second_ms="$(( (end_ns - start_ns) / 1000000 ))"
printf 'dry_run_ms=%s\nfirst_update_ms=%s\nsecond_update_ms=%s\n' "$dry_ms" "$first_ms" "$second_ms" | tee "$evidence/update-timings.log"
for log in update-dry update-first update-second; do
	grep -q 'All tools are up to date' "$evidence/$log.log" || fail "$log did not report up-to-date tools"
	if grep -q 'downloading\|installed 1 tool\|Upgraded' "$evidence/$log.log"; then
		fail "$log unexpectedly downloaded or upgraded a tool"
	fi
done
tools_snapshot dotfull /home/dotfull > "$evidence/tools-after-updates.tsv"
diff -u "$evidence/tools-before-updates.tsv" "$evidence/tools-after-updates.tsv" || fail "repeat updates changed managed binaries"
mise_cache_snapshot /home/dotfull > "$evidence/mise-cache-after-updates.tsv"
diff -u "$evidence/mise-cache-before-updates.tsv" "$evidence/mise-cache-after-updates.tsv" || fail "repeat updates changed Mise download cache"

section "Isolated single-tool upgrade fixture"
fixture="/home/dotfull/upgrade-fixture"
mkdir -p "$fixture/home" "$fixture/config/mise/conf.d" "$fixture/data" "$fixture/cache" "$fixture/state" "$fixture/repo/bin" "$fixture/repo/.config/mise/conf.d"
python3 - /home/dotfull/dotfiles/.config/mise/conf.d/00-dotfiles.toml "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml" <<'PY'
import json, sys, tomllib
from pathlib import Path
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
cp /home/dotfull/dotfiles/bin/dotfiles-cli-install \
	/home/dotfull/dotfiles/bin/dotfiles-cli-update \
	/home/dotfull/dotfiles/bin/dotfiles-mise-lib.sh \
	"$fixture/repo/bin/"
chmod 755 "$fixture/repo/bin/dotfiles-cli-install" "$fixture/repo/bin/dotfiles-cli-update"
ln -s "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml" "$fixture/config/mise/conf.d/00-dotfiles.toml"
fixture_project="$fixture/home/project-pinned"
mkdir -p "$fixture_project"
printf '[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n' > "$fixture_project/mise.toml"
chown -R dotfull:dotfull "$fixture"
fixture_env=(HOME="$fixture/home" USER=dotfull LOGNAME=dotfull SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 XDG_CONFIG_HOME="$fixture/config" XDG_DATA_HOME="$fixture/data" XDG_CACHE_HOME="$fixture/cache" XDG_STATE_HOME="$fixture/state" DOTFILES_MISE_BIN=/usr/bin/mise)
fixture_configured_file="$evidence/fixture-configured-tools.txt"
python3 - "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml" > "$fixture_configured_file" <<'PY'
import sys, tomllib
tools = tomllib.loads(open(sys.argv[1], encoding="utf-8").read())["tools"]
print("\n".join(sorted(tools)))
PY
fixture_snapshot() {
	local ls_json="$evidence/fixture-ls.json"
	local ls_tsv="$evidence/fixture-tools.tsv"
	local executables_tsv="$evidence/fixture-executables.tsv"
	local key version command path resolved hash mtime version_output
	sudo -u dotfull -H env -i "${fixture_env[@]}" /usr/bin/mise ls --global --json > "$ls_json"
	python3 - "$ls_json" "$fixture_configured_file" > "$ls_tsv" <<'PY'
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
	: > "$executables_tsv"
	while IFS=$'\t' read -r key version _; do
		sudo -u dotfull -H env -i "${fixture_env[@]}" /usr/bin/mise bin-paths --json "$key@$version" > "$evidence/fixture-bin-paths.json"
		python3 - "$key" "$version" "$evidence/fixture-bin-paths.json" >> "$executables_tsv" <<'PY'
import json, sys
key, version, serialized = sys.argv[1:4]
entries = json.load(open(serialized, encoding="utf-8"))
if not entries:
    sys.stderr.write(f"no fixture executables for {key}@{version}\n")
    sys.exit(1)
for entry in entries:
    print(key, version, entry["name"], entry["path"], str(entry.get("symlink", False)).lower(), sep="\t")
PY
	done < "$ls_tsv"
	while IFS=$'\t' read -r key version command path _; do
		resolved="$(readlink -f "$path")"
		version_output="$("$resolved" --version 2>/dev/null | head -1 || true)"
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$command" "$version_output" "$(sha256sum "$resolved" | awk '{print $1}')" "$(stat -c %Y "$resolved")" "$resolved" "$key"
	done < "$executables_tsv"
}
if ! sudo -u dotfull -H env -i "${fixture_env[@]}" \
	"$fixture/repo/bin/dotfiles-cli-install" > "$evidence/fixture-install-old.log" 2>&1; then
	cat "$evidence/fixture-install-old.log" >&2
	fail "fixture install failed"
fi
fixture_snapshot > "$evidence/fixture-before-upgrade.tsv"
sudo -u dotfull -H env -i "${fixture_env[@]}" /usr/bin/mise -C "$fixture_project" trust >/dev/null 2>&1 || true
if ! sudo -u dotfull -H env -i "${fixture_env[@]}" /usr/bin/mise -C "$fixture_project" install > "$evidence/fixture-project-install.log" 2>&1; then
	cat "$evidence/fixture-project-install.log" >&2
	fail "fixture pinned project install failed"
fi
project_pinned_hash_before="$(sha256sum "$fixture_project/mise.toml" | awk '{print $1}')"
global_bat_version="$(mise_which_user dotfull /home/dotfull bat)"
global_bat_version="$("$global_bat_version" --version 2>/dev/null | head -1 || true)"
cp /home/dotfull/dotfiles/.config/mise/conf.d/00-dotfiles.toml "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml"
chown dotfull:dotfull "$fixture/repo/.config/mise/conf.d/00-dotfiles.toml"
if ! sudo -u dotfull -H env -i "${fixture_env[@]}" \
	"$fixture/repo/bin/dotfiles-cli-update" > "$evidence/fixture-upgrade.log" 2>&1; then
	cat "$evidence/fixture-upgrade.log" >&2
	fail "fixture upgrade failed"
fi
fixture_after="$(fixture_snapshot)"
before_changed="$(cut -f1-4 "$evidence/fixture-before-upgrade.tsv" | grep -v '^bat' || true)"
after_changed="$(printf '%s\n' "$fixture_after" | cut -f1-4 | grep -v '^bat' || true)"
assert_eq "$after_changed" "$before_changed" "fixture upgrade changed non-bat tools"
printf '%s\n' "$fixture_after" | grep '^bat' | grep -qF "$global_bat_version" || fail "fixture bat did not upgrade to $global_bat_version"
grep -q 'Upgraded 1 tool' "$evidence/fixture-upgrade.log" || fail "fixture upgrade log did not report one tool"
grep -q 'aqua:sharkdp/bat' "$evidence/fixture-upgrade.log" || fail "fixture upgrade log did not name bat"
printf '%s\n' "$fixture_after" > "$evidence/fixture-after-upgrade.tsv"
pinned_bat="$(sudo -u dotfull -H env -i "${fixture_env[@]}" /usr/bin/mise -C "$fixture_project" which bat)"
case "$pinned_bat" in
	*/0.25.0/*) ;;
	*) fail "fixture project did not resolve pinned bat 0.25.0: $pinned_bat" ;;
esac
"$pinned_bat" --version | head -1 > "$evidence/fixture-pinned-bat-version.log"
live_assert_contains "$evidence/fixture-pinned-bat-version.log" '^bat 0\.25\.0' "fixture project pinned bat works"
assert_eq "$(sha256sum "$fixture_project/mise.toml" | awk '{print $1}')" "$project_pinned_hash_before" "fixture pinned project file changed by upgrade"

section "User config precedence and conflicting definitions"
user_fixture="/home/dotfull/config-fixture"
mkdir -p "$user_fixture/home" "$user_fixture/config/mise" "$user_fixture/state"
cat > "$user_fixture/config/mise/config.toml" <<'EOF'
[tools]
"aqua:jqlang/jq" = "latest"

[settings]
jobs = 2
minimum_release_age = "7d"
fetch_remote_versions_cache = "30m"
EOF
chown -R dotfull:dotfull "$user_fixture"
config_hash_before="$(sha256sum "$user_fixture/config/mise/config.toml" | awk '{print $1}')"
if ! sudo -u dotfull -H env -i HOME="$user_fixture/home" USER=dotfull LOGNAME=dotfull \
	SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 \
	XDG_CONFIG_HOME="$user_fixture/config" XDG_STATE_HOME="$user_fixture/state" \
	bash /home/dotfull/dotfiles/setup-config.sh --gui > "$evidence/user-config-setup.log" 2>&1; then
	cat "$evidence/user-config-setup.log" >&2
	fail "setup-config failed with existing user Mise config"
fi
[[ -L "$user_fixture/config/mise/conf.d/00-dotfiles.toml" ]] || fail "fragment not linked into user config fixture"
assert_eq "$(sha256sum "$user_fixture/config/mise/config.toml" | awk '{print $1}')" "$config_hash_before" "existing user Mise config was changed"
assert_eq "$(sudo -u dotfull -H env -i HOME="$user_fixture/home" USER=dotfull LOGNAME=dotfull SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 XDG_CONFIG_HOME="$user_fixture/config" XDG_STATE_HOME="$user_fixture/state" /usr/bin/mise settings get jobs | tr -d '\"')" "2" "user jobs override"
assert_eq "$(sudo -u dotfull -H env -i HOME="$user_fixture/home" USER=dotfull LOGNAME=dotfull SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 XDG_CONFIG_HOME="$user_fixture/config" XDG_STATE_HOME="$user_fixture/state" /usr/bin/mise settings get minimum_release_age | tr -d '\"')" "7d" "user release age override"
assert_eq "$(sudo -u dotfull -H env -i HOME="$user_fixture/home" USER=dotfull LOGNAME=dotfull SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 XDG_CONFIG_HOME="$user_fixture/config" XDG_STATE_HOME="$user_fixture/state" /usr/bin/mise settings get fetch_remote_versions_cache | tr -d '\"')" "30m" "user cache override"
if ! sudo -u dotfull -H env -i HOME="$user_fixture/home" USER=dotfull LOGNAME=dotfull \
	SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 \
	XDG_CONFIG_HOME="$user_fixture/config" XDG_DATA_HOME=/home/dotfull/.local/share \
	XDG_CACHE_HOME=/home/dotfull/.cache XDG_STATE_HOME="$user_fixture/state" \
	DOTFILES_MISE_BIN=/usr/bin/mise \
	/home/dotfull/dotfiles/bin/dotfiles-cli-install > "$evidence/user-config-install.log" 2>&1; then
	cat "$evidence/user-config-install.log" >&2
	fail "install helper failed with unrelated user tool"
fi
assert_eq "$(sha256sum "$user_fixture/config/mise/config.toml" | awk '{print $1}')" "$config_hash_before" "user config changed by install helper"
if sudo -u dotfull -H env -i HOME="$user_fixture/home" USER=dotfull LOGNAME=dotfull SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 XDG_CONFIG_HOME="$user_fixture/config" XDG_DATA_HOME=/home/dotfull/.local/share XDG_CACHE_HOME=/home/dotfull/.cache XDG_STATE_HOME="$user_fixture/state" /usr/bin/mise which jq >/dev/null 2>&1; then
	fail "unrelated user tool jq was installed by setup"
fi
alias_fixture="/home/dotfull/conflict-fixture"
mkdir -p "$alias_fixture/home" "$alias_fixture/config/mise/conf.d" "$alias_fixture/state"
ln -s /home/dotfull/dotfiles/.config/mise/conf.d/00-dotfiles.toml "$alias_fixture/config/mise/conf.d/00-dotfiles.toml"
printf '[tools]\nbat = "0.25.0"\n' > "$alias_fixture/config/mise/config.toml"
alias_hash="$(sha256sum "$alias_fixture/config/mise/config.toml" | awk '{print $1}')"
chown -R dotfull:dotfull "$alias_fixture"
set +e
sudo -u dotfull -H env -i HOME="$alias_fixture/home" USER=dotfull LOGNAME=dotfull \
	SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 \
	XDG_CONFIG_HOME="$alias_fixture/config" XDG_DATA_HOME=/home/dotfull/.local/share \
	XDG_CACHE_HOME=/home/dotfull/.cache XDG_STATE_HOME="$alias_fixture/state" \
	DOTFILES_MISE_BIN=/usr/bin/mise \
	/home/dotfull/dotfiles/bin/dotfiles-cli-install > "$evidence/conflict-install.out" 2> "$evidence/conflict-install.err"
conflict_rc=$?
set -e
[[ "$conflict_rc" -ne 0 ]] || fail "conflicting Mise tool definition was not rejected"
grep -q 'conflicting existing global Mise tool definition bat' "$evidence/conflict-install.err" || fail "conflict error did not explain the conflict"
assert_eq "$(sha256sum "$alias_fixture/config/mise/config.toml" | awk '{print $1}')" "$alias_hash" "conflicting user config was changed"

section "Full profile second run is idempotent and prunes stale repo links"
rm -f /home/dotfull/.zshrc
printf 'full drift\n' > /home/dotfull/.zshrc
chown dotfull:dotfull /home/dotfull/.zshrc
stale_link="/home/dotfull/.local/bin/cargo-binstall-latest"
ln -sfn /home/dotfull/dotfiles/bin/cargo-binstall-latest "$stale_link"
printf '%s\n' "$stale_link" >> /home/dotfull/.local/state/dotfiles/managed-links.tsv
unrelated_link="/home/dotfull/.local/bin/unrelated-keep"
ln -sfn /bin/true "$unrelated_link"
chown -h dotfull:dotfull "$stale_link" "$unrelated_link" 2>/dev/null || true
keyring_mtime_before="$(stat -c %Y /etc/apt/keyrings/mise-archive-keyring.asc)"
source_mtime_before="$(stat -c %Y /etc/apt/sources.list.d/mise.list)"
broken_shim="/home/dotfull/.local/share/mise/shims/unrelated-broken"
ln -s /nonexistent/unrelated-target "$broken_shim"
chown -h dotfull:dotfull "$broken_shim"
tools_snapshot dotfull /home/dotfull > "$evidence/tools-before-full-second.tsv"
run_user_log dotfull /home/dotfull full-second bash -c \
	'cd /home/dotfull/dotfiles && bash ./new.bash --gui'
[[ -L /home/dotfull/.zshrc ]] || fail "second full run did not restore .zshrc link"
full_backup="$(find /home/dotfull/.local/state/dotfiles -path '*/originals/home/dotfull/.zshrc' -type f | head -1 || true)"
[[ -n "$full_backup" && "$(cat "$full_backup")" == "full drift" ]] || fail "full drift backup missing"
[[ ! -L "$stale_link" && ! -e "$stale_link" ]] || fail "stale repo-owned symlink was not pruned"
[[ -L "$unrelated_link" ]] || fail "unrelated symlink was removed"
tools_snapshot dotfull /home/dotfull > "$evidence/tools-after-full-second.tsv"
diff -u "$evidence/tools-before-full-second.tsv" "$evidence/tools-after-full-second.tsv" || fail "second full setup changed or reinstalled managed binaries"
assert_eq "$(stat -c %Y /etc/apt/keyrings/mise-archive-keyring.asc)" "$keyring_mtime_before" "Mise keyring rewritten on repeat setup"
assert_eq "$(stat -c %Y /etc/apt/sources.list.d/mise.list)" "$source_mtime_before" "Mise APT source rewritten on repeat setup"
grep -q 'already installed' "$evidence/full-second.log" || fail "second full setup did not report already-installed tools"
if grep -q 'installed 1 tool\|installed 2 tools\|Upgraded' "$evidence/full-second.log"; then
	fail "second full setup unexpectedly installed or upgraded a managed tool"
fi
[[ -f /home/dotfull/.cargo/bin/starship ]] || fail "legacy Cargo binary was removed"

section "Retired rollback flag is rejected without changing state"
links_hash_before="$(sha256sum /home/dotfull/.local/state/dotfiles/managed-links.tsv | awk '{print $1}')"
profile_hash_before="$(sha256sum /home/dotfull/.local/state/dotfiles/profile | awk '{print $1}')"
backups_before="$(find /home/dotfull/.local/state/dotfiles -maxdepth 1 -type d -name 'dotfiles-setup-*' | sort)"
set +e
sudo -u dotfull -H env -i HOME=/home/dotfull USER=dotfull LOGNAME=dotfull SHELL=/bin/bash PATH="$standard_path" TERM=xterm-256color LANG=en_US.UTF-8 bash /home/dotfull/dotfiles/setup-config.sh --rollback > "$evidence/rollback-retired.out" 2> "$evidence/rollback-retired.err"
rollback_rc=$?
set -e
[[ "$rollback_rc" -ne 0 ]] || fail "retired rollback flag unexpectedly succeeded"
grep -q 'retired' "$evidence/rollback-retired.err" || fail "retired rollback rejection did not explain retirement"
assert_eq "$(sha256sum /home/dotfull/.local/state/dotfiles/managed-links.tsv | awk '{print $1}')" "$links_hash_before" "retired rollback changed managed links"
assert_eq "$(sha256sum /home/dotfull/.local/state/dotfiles/profile | awk '{print $1}')" "$profile_hash_before" "retired rollback changed profile"
assert_eq "$(find /home/dotfull/.local/state/dotfiles -maxdepth 1 -type d -name 'dotfiles-setup-*' | sort)" "$backups_before" "retired rollback changed backups"
[[ -L /home/dotfull/.zshrc ]] || fail "retired rollback changed .zshrc link"

section "Running deterministic tests and CI-equivalent checks in guest"
python3 -m venv /tmp/dotfiles-ruff-venv
/tmp/dotfiles-ruff-venv/bin/pip install --quiet ruff==0.16.8
cd "$staging"
python3 -m unittest discover -s tests -v > "$evidence/unit-tests.log" 2>&1 || {
	tail -100 "$evidence/unit-tests.log" >&2
	fail "unit tests failed in guest"
}
shellcheck -x new.bash setup-config.sh bin/dotfiles-cli-install bin/dotfiles-cli-update \
	bin/dotfiles-mise-lib.sh bin/dotfiles-rustup-update bin/dotfiles-rust-update \
	bin/dotfiles-ai-build bin/rustup-report tests/live-common.sh \
	tests/run-macos-arm64-live.sh tests/run-ubuntu-arm64-lima.sh tests/ubuntu-arm64-live.sh \
	> "$evidence/shellcheck.log" 2>&1 || {
	cat "$evidence/shellcheck.log" >&2
	fail "shellcheck failed in guest"
}
/tmp/dotfiles-ruff-venv/bin/ruff check tests > "$evidence/ruff.log" 2>&1 || {
	cat "$evidence/ruff.log" >&2
	fail "ruff failed in guest"
}
bash -n new.bash setup-config.sh bin/dotfiles-cli-install bin/dotfiles-cli-update \
	bin/dotfiles-mise-lib.sh bin/dotfiles-rustup-update bin/dotfiles-rust-update \
	bin/dotfiles-ai-build bin/rustup-report tests/live-common.sh \
	tests/run-macos-arm64-live.sh tests/run-ubuntu-arm64-lima.sh tests/ubuntu-arm64-live.sh
zsh -n .zshenv .zprofile .zshrc

section "Guest live test summary"
printf 'Ubuntu %s %s %s\n' "$VERSION_ID" "$(uname -m)" "$(dpkg --print-architecture)"
printf 'Minimal profile: passed twice without Mise\n'
printf 'Full profile: passed twice with Mise %s\n' "$(user_out dotfull /home/dotfull /usr/bin/mise --version | awk '{print $1}')"
printf 'Pinned project after single-tool upgrade: bat 0.25.0\n'
printf 'Retired rollback rejection: unchanged state\n'
printf 'Managed tool paths and architecture:\n'
cat "$evidence/full-tools-paths.log"
printf 'Managed tool versions:\n'
cat "$evidence/full-tools-versions.log"
printf 'Update timings:\n'
cat "$evidence/update-timings.log"
printf 'Fixture upgrade log:\n'
cat "$evidence/fixture-upgrade.log"
printf 'Exclusions:\n'
cat "$evidence/exclusions.log"
printf 'Evidence directory inside guest: %s\n' "$evidence"
printf 'ALL UBUNTU ARM64 LIVE CHECKS PASSED\n'
