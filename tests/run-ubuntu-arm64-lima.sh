#!/usr/bin/env bash
# shellcheck disable=SC2329
set -euo pipefail

repo_dir="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
	printf 'Error: this harness requires an Apple Silicon macOS host.\n' >&2
	exit 1
fi

limactl_bin="${LIMACTL:-$(command -v limactl || true)}"
if [[ -z "$limactl_bin" || ! -x "$limactl_bin" ]]; then
	printf 'Error: limactl was not found. Set LIMACTL=/path/to/limactl or install Lima 2.x.\n' >&2
	exit 1
fi

tmp_root="$(mktemp -d /private/tmp/dfl.XXXXXX)"
export LIMA_HOME="$tmp_root/lima"
instance="u"
evidence_dir="${EVIDENCE_DIR:-}"
keep_vm="${KEEP_VM:-0}"

cleanup() {
	local status=$?
	if [[ "$keep_vm" == "1" ]]; then
		printf 'Keeping Lima instance %s with LIMA_HOME=%s\n' "$instance" "$LIMA_HOME" >&2
	else
		"$limactl_bin" delete -f "$instance" >/dev/null 2>&1 || true
		rm -rf "$tmp_root"
	fi
	exit "$status"
}
trap cleanup EXIT HUP INT TERM

"$limactl_bin" start --tty=false --name "$instance" --cpus 2 --memory 4 --disk 20 \
	--vm-type vz --plain --mount-none --timeout 15m template:ubuntu-26.04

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
	-cf - . | "$limactl_bin" shell "$instance" -- sh -ec \
	'rm -rf /tmp/dotfiles && mkdir -p /tmp/dotfiles && tar -xf - -C /tmp/dotfiles'

run_status=0
if [[ -n "$evidence_dir" ]]; then
	mkdir -p "$evidence_dir"
	log_file="$evidence_dir/ubuntu-arm64-live.log"
	"$limactl_bin" shell "$instance" -- sudo bash /tmp/dotfiles/tests/ubuntu-arm64-live.sh /tmp/dotfiles | tee "$log_file" || run_status=$?
	"$limactl_bin" shell "$instance" -- sudo tar -C /tmp/dotfiles-live-evidence -cf - . > "$evidence_dir/guest-evidence.tar" || true
else
	"$limactl_bin" shell "$instance" -- sudo bash /tmp/dotfiles/tests/ubuntu-arm64-live.sh /tmp/dotfiles || run_status=$?
fi
exit "$run_status"
