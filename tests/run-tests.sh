#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
passed=0
SANDBOX=''
TEST_LOG=''
TEST_UNAME=''
TEST_UNINSTALLED=''
TEST_APT_UPDATE_FAIL='0'
TEST_GHOSTTY_AVAILABLE='0'
TEST_GPG_FAIL='0'
RUN_OUTPUT=''
RUN_STATUS=0
CLEANUP_DIRS=''

cleanup() {
	local dir
	local IFS=':'
	for dir in $CLEANUP_DIRS; do
		if [[ -n "$dir" ]]; then
			rm -rf "$dir"
		fi
	done
}

trap cleanup EXIT

pass() {
	passed=$((passed + 1))
	printf 'ok %d - %s\n' "$passed" "$1"
}

fail() {
	printf 'not ok - %s\n' "$1" >&2
	exit 1
}

assert_log_contains() {
	grep -qF -- "$1" "$TEST_LOG" || fail "expected call log to contain: $1"
}

assert_log_absent() {
	if grep -qF -- "$1" "$TEST_LOG"; then
		fail "expected call log to be absent: $1"
	fi
}

assert_output_contains() {
	[[ "$RUN_OUTPUT" == *"$1"* ]] || fail "expected output to contain: $1"
}

assert_status() {
	[[ "$RUN_STATUS" -eq "$1" ]] || fail "expected status $1, got $RUN_STATUS (output: $RUN_OUTPUT)"
}

write_stub() {
	local path="$1"
	cat > "$path"
	chmod +x "$path"
}

prepare_sandbox() {
	local platform="$1"
	SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-test.XXXXXX")"
	CLEANUP_DIRS="$CLEANUP_DIRS:$SANDBOX"
	mkdir -p \
		"$SANDBOX/bin" \
		"$SANDBOX/tmp" \
		"$SANDBOX/home/.cargo/bin" \
		"$SANDBOX/home/Library/LaunchAgents" \
		"$SANDBOX/repo/bin" \
		"$SANDBOX/brew/bin" \
		"$SANDBOX/etc/apt/keyrings" \
		"$SANDBOX/etc/apt/sources.list.d"
	TEST_LOG="$SANDBOX/calls.log"
	: > "$TEST_LOG"
	TEST_UNINSTALLED=''
	TEST_APT_UPDATE_FAIL='0'
	TEST_GHOSTTY_AVAILABLE='0'
	TEST_GPG_FAIL='0'
	if [[ "$platform" == "mac" ]]; then
		TEST_UNAME='Darwin'
	else
		TEST_UNAME='Linux'
	fi
	cp "$repo_dir/new.bash" "$SANDBOX/repo/new.bash"
	write_stub "$SANDBOX/repo/setup-config.sh" <<'EOF'
#!/usr/bin/env bash
printf 'setup-config %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
	write_stub "$SANDBOX/repo/bin/dotfiles-cli-install" <<'EOF'
#!/usr/bin/env bash
printf 'dotfiles-cli-install\n' >> "$TEST_LOG"
exit 0
EOF
	write_stub "$SANDBOX/home/.cargo/bin/rustup" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
	toolchain) printf 'stable (default)\n' ;;
esac
exit 0
EOF
	write_stub "$SANDBOX/bin/zsh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
	write_stub "$SANDBOX/brew/bin/dufs" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
	write_stub "$SANDBOX/bin/mktemp" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-d" ]]; then
	shift
	/usr/bin/mktemp -d "${1:-$TEST_ROOT/tmp/tmp.XXXXXX}"
else
	/usr/bin/mktemp "${1:-$TEST_ROOT/tmp/tmp.XXXXXX}"
fi
EOF
	write_stub "$SANDBOX/bin/uname" <<'EOF'
#!/usr/bin/env bash
if [[ $# -eq 0 || "${1:-}" == "-s" ]]; then
	printf '%s\n' "${TEST_UNAME:-Darwin}"
	exit 0
fi
/usr/bin/uname "$@"
EOF
	write_stub "$SANDBOX/bin/lsb_release" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
	-si) printf 'Ubuntu\n' ;;
	-sr) printf '26.04\n' ;;
	-sc) printf 'resolute\n' ;;
	*) printf '\n' ;;
esac
exit 0
EOF
	write_stub "$SANDBOX/bin/brew" <<'EOF'
#!/usr/bin/env bash
printf 'brew %s\n' "$*" >> "$TEST_LOG"
case "${1:-}" in
	shellenv) exit 0 ;;
	--prefix) printf '%s\n' "${TEST_BREW_PREFIX:-/tmp/brew}" ;;
	list)
		if [[ "${2:-}" == "--cask" ]]; then
			exit 1
		fi
		exit 0
		;;
	*) exit 0 ;;
esac
EOF
	write_stub "$SANDBOX/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >> "$TEST_LOG"
first="${1:-}"
if [[ "$first" == "chsh" || "$first" == "enable" || "$first" == "bootout" || "$first" == "loginctl" ]]; then
	exit 0
fi
if [[ "$first" == "apt-get" ]]; then
	shift
	exec apt-get "$@"
fi
for arg in "$@"; do
	case "$arg" in
		/*)
			if [[ "$arg" != "$TEST_ROOT" && "$arg" != "$TEST_ROOT"/* ]]; then
				printf 'BLOCKED %s\n' "$*" >> "$TEST_LOG"
				exit 97
			fi
			;;
	esac
done
case "$first" in
	mkdir|install|mv|rm) exec "$@" ;;
	*)
		printf 'BLOCKED %s\n' "$*" >> "$TEST_LOG"
		exit 97
		;;
esac
EOF
	write_stub "$SANDBOX/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
printf 'apt-get %s\n' "$*" >> "$TEST_LOG"
if [[ "${1:-}" == "update" && "${TEST_APT_UPDATE_FAIL:-0}" == "1" ]]; then
	exit 1
fi
exit 0
EOF
	write_stub "$SANDBOX/bin/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf 'dpkg-query %s\n' "$*" >> "$TEST_LOG"
package="${!#}"
if [[ "${TEST_UNINSTALLED:-}" == *"|$package|"* ]]; then
	printf 'un'
	exit 1
fi
printf 'ii '
exit 0
EOF
	write_stub "$SANDBOX/bin/apt-cache" <<'EOF'
#!/usr/bin/env bash
printf 'apt-cache %s\n' "$*" >> "$TEST_LOG"
if [[ "${1:-}" == "show" && "${2:-}" == "ghostty" ]]; then
	if [[ "${TEST_GHOSTTY_AVAILABLE:-0}" == "1" ]]; then
		exit 0
	fi
	exit 100
fi
exit 0
EOF
	write_stub "$SANDBOX/bin/gpg" <<'EOF'
#!/usr/bin/env bash
printf 'gpg %s\n' "$*" >> "$TEST_LOG"
last="${!#}"
if [[ " $* " == *" --list-packets "* ]]; then
	[[ -s "$last" ]] && exit 0
	exit 1
fi
if [[ " $* " == *" --dearmor "* ]]; then
	output=''
	previous=''
	for arg in "$@"; do
		if [[ "$previous" == "--output" ]]; then
			output="$arg"
		fi
		previous="$arg"
	done
	if [[ "${TEST_GPG_FAIL:-0}" == "1" ]]; then
		exit 1
	fi
	if [[ -s "$last" && -n "$output" ]]; then
		printf 'FAKE-BINARY-KEY\n' > "$output"
		exit 0
	fi
	exit 1
fi
exit 1
EOF
	write_stub "$SANDBOX/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$TEST_LOG"
output=''
url=''
previous=''
for arg in "$@"; do
	if [[ "$previous" == "-o" || "$previous" == "--output" ]]; then
		output="$arg"
	fi
	if [[ "$arg" == http://* || "$arg" == https://* ]]; then
		url="$arg"
	fi
	previous="$arg"
done
if [[ -n "${TEST_CURL_FAIL_URL:-}" && "$url" == *"$TEST_CURL_FAIL_URL"* ]]; then
	exit 22
fi
if [[ "$url" == *"pubkey.gpg"* ]]; then
	if [[ -n "$output" ]]; then
		printf 'FAKE-ASCII-KEY\n' > "$output"
	else
		printf 'FAKE-ASCII-KEY\n'
	fi
	exit 0
fi
if [[ "$url" == http://127.0.0.1:* ]]; then
	exit 0
fi
if [[ -n "$output" && "$output" != /dev/null ]]; then
	printf 'FAKE\n' > "$output"
fi
exit 0
EOF
	write_stub "$SANDBOX/bin/git" <<'EOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$TEST_LOG"
if [[ "${1:-}" == "config" && "${2:-}" == "--global" && "${3:-}" == "--get" ]]; then
	exit 1
fi
if [[ "${1:-}" == "clone" ]]; then
	destination="${!#}"
	mkdir -p "$destination"
	printf '#!/usr/bin/env bash\nexit 0\n' > "$destination/setup.sh"
	chmod +x "$destination/setup.sh"
fi
exit 0
EOF
	write_stub "$SANDBOX/bin/mise" <<'EOF'
#!/usr/bin/env bash
printf 'mise %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
	write_stub "$SANDBOX/bin/opencode" <<'EOF'
#!/usr/bin/env bash
printf 'opencode %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
	write_stub "$SANDBOX/bin/unzip" <<'EOF'
#!/usr/bin/env bash
printf 'unzip %s\n' "$*" >> "$TEST_LOG"
destination=''
previous=''
for arg in "$@"; do
	if [[ "$previous" == "-d" ]]; then
		destination="$arg"
	fi
	previous="$arg"
done
if [[ -n "$destination" ]]; then
	mkdir -p "$destination"
	: > "$destination/CaskaydiaCoveNerdFontMono-Regular.ttf"
fi
exit 0
EOF
	write_stub "$SANDBOX/bin/fc-cache" <<'EOF'
#!/usr/bin/env bash
printf 'fc-cache %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
	write_stub "$SANDBOX/bin/npm" <<'EOF'
#!/usr/bin/env bash
printf 'npm %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
	write_stub "$SANDBOX/bin/dscl" <<'EOF'
#!/usr/bin/env bash
printf 'dscl %s\n' "$*" >> "$TEST_LOG"
printf 'UserShell: %s\n' "$TEST_ZSH"
exit 0
EOF
	write_stub "$SANDBOX/bin/getent" <<'EOF'
#!/usr/bin/env bash
printf 'getent %s\n' "$*" >> "$TEST_LOG"
printf 'user:x:1000:1000::/home/user:%s\n' "$TEST_ZSH"
exit 0
EOF
	write_stub "$SANDBOX/bin/launchctl" <<'EOF'
#!/usr/bin/env bash
printf 'launchctl %s\n' "$*" >> "$TEST_LOG"
state_file="$TEST_ROOT/launchctl-loaded"
case "${1:-}" in
	print)
		if [[ -f "$state_file" ]]; then
			printf 'state = running\n'
			exit 0
		fi
		exit 113
		;;
	bootstrap)
		: > "$state_file"
		exit 0
		;;
	bootout)
		rm -f "$state_file"
		exit 0
		;;
	*) exit 0 ;;
esac
EOF
	write_stub "$SANDBOX/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
	mkdir -p "$SANDBOX/home/.local/share/mise/shims"
	write_stub "$SANDBOX/home/.local/share/mise/shims/dufs" <<'EOF'
#!/usr/bin/env bash
printf 'dufs %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
}

run_new_bash() {
	: > "$TEST_LOG"
	set +e
	RUN_OUTPUT="$(
		cd "$SANDBOX/home" || exit 1
		env \
			HOME="$SANDBOX/home" \
			XDG_CONFIG_HOME="$SANDBOX/home/.config" \
			XDG_STATE_HOME="$SANDBOX/home/.local/state" \
			XDG_DATA_HOME="$SANDBOX/home/.local/share" \
			XDG_CACHE_HOME="$SANDBOX/home/.cache" \
			TMPDIR="$SANDBOX/tmp" \
			APT_KEYRINGS_DIR="$SANDBOX/etc/apt/keyrings" \
			APT_SOURCES_DIR="$SANDBOX/etc/apt/sources.list.d" \
			TEST_ROOT="$SANDBOX" \
			TEST_LOG="$TEST_LOG" \
			TEST_UNAME="$TEST_UNAME" \
			TEST_ZSH="$SANDBOX/bin/zsh" \
			TEST_BREW_PREFIX="$SANDBOX/brew" \
			TEST_UNINSTALLED="$TEST_UNINSTALLED" \
			TEST_APT_UPDATE_FAIL="$TEST_APT_UPDATE_FAIL" \
			TEST_GHOSTTY_AVAILABLE="$TEST_GHOSTTY_AVAILABLE" \
			TEST_GPG_FAIL="$TEST_GPG_FAIL" \
			TEST_CURL_FAIL_URL="${TEST_CURL_FAIL_URL:-}" \
			PATH="$SANDBOX/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
			/bin/bash "$SANDBOX/repo/new.bash" "$@" 2>&1
	)"
	RUN_STATUS=$?
	set -e
}

test_argument_parsing() {
	local output status
	output="$(bash "$repo_dir/new.bash" --help)"
	[[ "$output" == *"--gui"* && "$output" == *"--dufs"* && "$output" == *"--warp"* ]] || fail "help output missing flags"
	set +e
	output="$(bash "$repo_dir/new.bash" --unknown 2>&1)"
	status=$?
	set -e
	[[ "$status" -eq 64 ]] || fail "unknown option should exit 64, got $status"
	[[ "$output" == *"Unknown option: --unknown"* ]] || fail "unknown option message missing"
	pass "argument parsing and help"
}

test_macos_additive_flags() {
	prepare_sandbox mac
	run_new_bash
	assert_status 0
	assert_output_contains "All done"
	assert_log_contains "setup-config "
	assert_log_absent "setup-config --gui"
	assert_log_absent "setup-config --dufs"
	assert_log_absent "cloudflare-warp"
	assert_log_absent "dufs"
	assert_log_absent "ghostty"
	assert_log_absent "launchctl"

	run_new_bash --warp
	assert_status 0
	assert_output_contains "--accept-tos"
	assert_log_contains "brew list --cask cloudflare-warp"
	assert_log_contains "brew install --cask cloudflare-warp"
	assert_log_absent "dufs"
	assert_log_absent "ghostty"
	assert_log_absent "launchctl"
	assert_log_absent "setup-config --gui"

	run_new_bash --dufs
	assert_status 0
	assert_log_contains "setup-config --dufs"
	assert_log_contains "launchctl bootstrap"
	assert_log_absent "brew list --formula dufs"
	assert_log_absent "cloudflare-warp"
	assert_log_absent "ghostty"
	assert_log_absent "setup-config --gui"
	[[ -f "$SANDBOX/home/Library/LaunchAgents/local.dotfiles.dufs.plist" ]] || fail "dufs LaunchAgent plist missing"
	grep -qF "<string>$SANDBOX/home/.local/share/mise/shims/dufs</string>" "$SANDBOX/home/Library/LaunchAgents/local.dotfiles.dufs.plist" || fail "LaunchAgent does not use the Mise dufs shim"

	run_new_bash
	assert_status 0
	assert_log_absent "cloudflare-warp"
	assert_log_absent "dufs"
	assert_log_absent "ghostty"
	assert_log_absent "launchctl"
	assert_log_absent "setup-config --gui"
	assert_log_absent "setup-config --dufs"
	assert_log_absent "rm "
	pass "macOS flags are additive and no-flag reruns touch nothing"
}

test_linux_warp_repository() {
	local keyring list_file
	prepare_sandbox linux
	TEST_UNINSTALLED='|cloudflare-warp|'
	keyring="$SANDBOX/etc/apt/keyrings/cloudflare-warp-archive-keyring.gpg"
	list_file="$SANDBOX/etc/apt/sources.list.d/cloudflare-warp.list"
	: > "$keyring"
	run_new_bash --warp
	assert_status 0
	assert_output_contains "--accept-tos"
	assert_log_contains "https://pkg.cloudflareclient.com/pubkey.gpg"
	assert_log_contains "gpg --yes --dearmor"
	assert_log_contains "apt-get update"
	assert_log_contains "apt-get install -y cloudflare-warp"
	[[ -s "$keyring" ]] || fail "empty pre-existing keyring was not replaced"
	[[ -s "$list_file" ]] || fail "cloudflare-warp.list missing"
	grep -qF "deb [signed-by=$keyring] https://pkg.cloudflareclient.com/ resolute main" "$list_file" || fail "unexpected apt source line: $(cat "$list_file")"
	assert_log_absent "BLOCKED"
	assert_log_absent "warp-cli"

	TEST_UNINSTALLED=''
	run_new_bash --dufs
	assert_status 0
	assert_output_contains "Configuring dufs file server on port 8010"
	assert_log_contains "setup-config --dufs"
	assert_log_contains "systemctl --user enable --now dufs.service"
	assert_log_contains "sudo loginctl enable-linger"
	assert_log_absent "apt-get install -y dufs"
	assert_log_absent "brew"
	assert_log_absent "launchctl"
	assert_log_absent "warp-cli"
	[[ -f "$SANDBOX/home/.config/systemd/user/dufs.service" ]] || fail "systemd dufs.service missing"
	grep -qF "ExecStart=$SANDBOX/home/.local/share/mise/shims/dufs -b 0.0.0.0 -p 8010 --allow-archive --allow-search --compress none --hidden .*,*.parts \"$SANDBOX/home/Downloads/dufs\"" "$SANDBOX/home/.config/systemd/user/dufs.service" || fail "unexpected dufs.service ExecStart"
	pass "simulated Ubuntu WARP apt repository and Mise dufs service"

	prepare_sandbox linux
	TEST_UNINSTALLED='|cloudflare-warp|'
	TEST_APT_UPDATE_FAIL='1'
	run_new_bash --warp
	[[ "$RUN_STATUS" -ne 0 ]] || fail "apt update failure should fail setup"
	assert_output_contains "apt-get update failed"
	assert_log_absent "apt-get install -y cloudflare-warp"
	pass "apt update failures propagate"
}

test_linux_gui_apt_handling() {
	prepare_sandbox linux
	TEST_APT_UPDATE_FAIL='1'
	run_new_bash --gui
	[[ "$RUN_STATUS" -ne 0 ]] || fail "GUI apt update failure should fail setup"
	assert_output_contains "apt-get update failed"
	[[ "$RUN_OUTPUT" != *"Ghostty is unavailable in apt"* ]] || fail "apt update failure was misreported as unavailable Ghostty"
	assert_log_absent "apt-get install -y cloudflare-warp"
	pass "GUI apt update failures are not masked as missing Ghostty"

	prepare_sandbox linux
	TEST_GHOSTTY_AVAILABLE='0'
	run_new_bash --gui
	assert_status 0
	assert_output_contains "Ghostty is unavailable in apt; skipping."
	assert_output_contains "All done"
	assert_log_contains "setup-config --gui"
	assert_log_contains "apt-cache show ghostty"
	assert_log_absent "cloudflare-warp"
	assert_log_absent "dufs"
	pass "unavailable Ghostty is reported and skipped"
}

test_setup_config_additive_and_backup() {
	local root home config state backups output count before
	root="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-config-test.XXXXXX")"
	CLEANUP_DIRS="$CLEANUP_DIRS:$root"
	home="$root/home"
	config="$root/config"
	state="$root/state"
	mkdir -p "$home" "$config/ai" "$state"
	printf 'CUSTOM-AGENTS-CONTENT\n' > "$config/ai/AGENTS.md"
	printf -- '- TEST-LOCAL-RULE\n' > "$config/ai/AGENTS.local.md"

	HOME="$home" XDG_CONFIG_HOME="$config" XDG_STATE_HOME="$state" bash "$repo_dir/setup-config.sh" > "$root/first.log"
	[[ -L "$home/.zshrc" ]] || fail ".zshrc was not linked"
	[[ -L "$config/ai/AGENTS.md" ]] && fail "AGENTS.md should be a generated file"
	[[ -f "$config/ai/AGENTS.md" ]] || fail "AGENTS.md was not generated"
	grep -qF "\`setup-config.sh\` combines them into" "$config/ai/AGENTS.md" || fail "generated AGENTS.md has stale wording"
	grep -qF 'TEST-LOCAL-RULE' "$config/ai/AGENTS.md" || fail "local AGENTS rule was not appended"
	[[ ! -e "$config/ghostty/config.ghostty" ]] || fail "ghostty config linked without --gui"
	[[ ! -e "$config/mise/conf.d/10-dotfiles-dufs.toml" ]] || fail "dufs mise fragment linked without --dufs"
	backups="$state/dotfiles/backups"
	count="$(find "$backups" -type f -name AGENTS.md | wc -l | tr -d ' ')"
	[[ "$count" == "1" ]] || fail "expected 1 backup of custom AGENTS.md, found $count"
	find "$backups" -type f -name AGENTS.md -exec grep -qF 'CUSTOM-AGENTS-CONTENT' {} \; || fail "custom AGENTS.md content missing from backup"

	HOME="$home" XDG_CONFIG_HOME="$config" XDG_STATE_HOME="$state" bash "$repo_dir/setup-config.sh" --gui --dufs > "$root/gui.log"
	[[ -L "$config/ghostty/config.ghostty" ]] || fail "ghostty config not linked by --gui"
	[[ -L "$config/opencode/commands/web-debug.md" ]] || fail "web-debug command not linked by --gui"
	[[ -f "$config/cd4a/config.json" ]] || fail "cd4a config seed missing after --gui"
	[[ -L "$config/mise/conf.d/10-dotfiles-dufs.toml" ]] || fail "dufs mise fragment not linked by --dufs"
	[[ "$config/mise/conf.d/10-dotfiles-dufs.toml" -ef "$repo_dir/.config/mise/conf.d/10-dotfiles-dufs.toml" ]] || fail "dufs mise fragment points to wrong file"

	output="$(readlink "$config/ghostty/config.ghostty")"
	HOME="$home" XDG_CONFIG_HOME="$config" XDG_STATE_HOME="$state" bash "$repo_dir/setup-config.sh" > "$root/plain.log"
	[[ -L "$config/ghostty/config.ghostty" ]] || fail "ghostty link removed by no-flag rerun"
	[[ "$(readlink "$config/ghostty/config.ghostty")" == "$output" ]] || fail "ghostty link changed by no-flag rerun"
	[[ -L "$config/opencode/commands/web-debug.md" ]] || fail "web-debug link removed by no-flag rerun"
	[[ -f "$config/cd4a/config.json" ]] || fail "cd4a config removed by no-flag rerun"
	[[ -L "$config/mise/conf.d/10-dotfiles-dufs.toml" ]] || fail "dufs mise fragment removed by no-flag rerun"
	before="$(find "$backups" -type f -name AGENTS.md | wc -l | tr -d ' ')"
	[[ "$before" == "1" ]] || fail "identical AGENTS.md was backed up again"
	rm -rf "$root"
	pass "setup-config additive links and AGENTS.md backup"
}

test_mise_lib_json_parity() {
	local target source extra_target extra_source fixture output
	target='/target/00-dotfiles.toml'
	source='/source/00-dotfiles.toml'
	extra_target='/target/10-dotfiles-dufs.toml'
	extra_source='/source/10-dotfiles-dufs.toml'
	fixture="$(mktemp "${TMPDIR:-/tmp}/dotfiles-mise-fixture.XXXXXX")"
	write_stub "$fixture.mise" <<'EOF'
#!/usr/bin/env bash
cat "$MISE_FIXTURE_CONFIG"
EOF
	cat > "$fixture.config" <<EOF
[
  {"path": "$source", "tools": ["zellij", "jq", "jq"]},
  {"path": "$target", "tools": ["zellij", "node"]},
  {"path": "$extra_source", "tools": ["github:sigoden/dufs"]},
  {"path": "/other/config.toml", "tools": ["other"]}
]
EOF
	# shellcheck source=/dev/null
	source "$repo_dir/bin/dotfiles-mise-lib.sh"
	# shellcheck disable=SC2034
	DOTFILES_MISE_CONFIG_FILES=("$target" "$extra_target")
	# shellcheck disable=SC2034
	DOTFILES_TRACKED_CONFIG_FILES=("$source" "$extra_source")
	output="$(MISE_FIXTURE_CONFIG="$fixture.config" dotfiles_mise_declared_tools "$fixture.mise" "$fixture")"
	[[ "$output" == "$(printf 'github:sigoden/dufs\njq\nnode\nzellij')" ]] || fail "declared tools mismatch: $output"
	cat > "$fixture.managed" <<EOF
{
  "a": [{"installed": true, "active": true, "source": {"path": "$target"}}],
  "b": [{"installed": true, "source": {"path": "$source"}}],
  "c": [{"installed": true, "active": false, "source": {"path": "$target"}}],
  "d": [{"installed": false, "active": true, "source": {"path": "$target"}}],
  "e": [{"installed": true, "active": true, "source": {"path": "/other"}}],
  "f": [{"installed": true, "active": true, "source": null}],
  "g": [{"installed": true, "active": true, "source": "bad"}],
  "h": [{"installed": true, "active": true, "source": {"path": "$source"}}],
  "i": [{"installed": true, "active": true, "source": {"path": "$extra_source"}}]
}
EOF
	output="$(dotfiles_mise_managed_keys < "$fixture.managed")"
	[[ "$output" == "$(printf 'a\nb\nh\ni')" ]] || fail "managed keys mismatch: $output"
	rm -f "$fixture" "$fixture.mise" "$fixture.config" "$fixture.managed"
	pass "mise helper JSON parsing"
}

test_argument_parsing
test_macos_additive_flags
test_linux_warp_repository
test_linux_gui_apt_handling
test_setup_config_additive_and_backup
test_mise_lib_json_parity

printf '1..%d\n' "$passed"
