#!/usr/bin/env bash

live_fail() {
	printf 'FAIL: %s\n' "$*" >&2
	exit 1
}

live_section() {
	printf '\n=== %s ===\n' "$*"
}

live_assert_eq() {
	if [[ "$1" != "$2" ]]; then
		live_fail "expected '$2' but got '$1': ${3:-}"
	fi
}

live_assert_exact_line() {
	local file="$1"
	local line="$2"
	local label="${3:-$1}"
	if ! grep -Fqx -- "$line" "$file"; then
		live_fail "$label is missing line: $line"
	fi
}

live_assert_contains() {
	local file="$1"
	local pattern="$2"
	local label="${3:-$1}"
	if ! grep -Eq -- "$pattern" "$file"; then
		live_fail "$label is missing pattern: $pattern"
	fi
}

live_assert_path_order() {
	local log="$1"
	local ranks rest mise_rank cargo_rank
	ranks="$(grep '^path_ranks:' "$log" | tail -1 || true)"
	[[ -n "$ranks" ]] || live_fail "missing path_ranks marker in $log"
	rest="${ranks#path_ranks:}"
	mise_rank="${rest%%:*}"
	rest="${rest#*:}"
	cargo_rank="${rest%%:*}"
	[[ "$mise_rank" =~ ^[0-9]+$ && "$cargo_rank" =~ ^[0-9]+$ ]] || \
		live_fail "invalid path ranks in $log: $ranks"
	if (( mise_rank == 0 || cargo_rank == 0 )); then
		live_fail "missing Mise or Cargo PATH entry in $log: $ranks"
	fi
	if (( mise_rank >= cargo_rank )); then
		live_fail "Mise PATH rank $mise_rank is not ahead of Cargo rank $cargo_rank in $log"
	fi
}

live_assert_starship_initialized() {
	local log="$1"
	live_assert_exact_line "$log" "starship_shell=zsh" "actual Starship initialization"
	live_assert_exact_line "$log" "starship_hook=prompt_starship_precmd: function" "actual Starship initialization"
	live_assert_exact_line "$log" "starship_prompt=yes" "actual Starship initialization"
}

live_assert_rustup_proxies() {
	local log="$1"
	local home="$2"
	local name path real
	for name in cargo rustc; do
		path="$(grep "^${name}_path=" "$log" | tail -1 || true)"
		live_assert_eq "$path" "${name}_path=$home/.cargo/bin/$name" "$name rustup proxy path"
		live_assert_contains "$log" "^${name}_version=${name} [0-9]" "$name rustup proxy version"
		real="$(grep "^rustup_which_${name}=" "$log" | tail -1 || true)"
		real="${real#*=}"
		case "$real" in
			"$home"/.rustup/toolchains/*) ;;
			*) live_fail "$name did not resolve through rustup: $real" ;;
		esac
		[[ -x "$real" ]] || live_fail "$name rustup target is not executable: $real"
	done
}
