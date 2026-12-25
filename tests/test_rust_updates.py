import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUSTUP_UPDATE = ROOT / "bin" / "dotfiles-rustup-update"
RUST_WRAPPER = ROOT / "bin" / "dotfiles-rust-update"
SHELL_HELPERS = [
    ROOT / "new.bash",
    ROOT / "setup-config.sh",
    ROOT / "bin" / "dotfiles-cli-install",
    ROOT / "bin" / "dotfiles-cli-update",
    ROOT / "bin" / "dotfiles-mise-lib.sh",
    ROOT / "bin" / "dotfiles-rustup-update",
    ROOT / "bin" / "dotfiles-rust-update",
    ROOT / "bin" / "dotfiles-ai-build",
    ROOT / "bin" / "rustup-report",
    ROOT / "tests" / "live-common.sh",
    ROOT / "tests" / "run-macos-arm64-live.sh",
    ROOT / "tests" / "run-ubuntu-arm64-lima.sh",
    ROOT / "tests" / "ubuntu-arm64-live.sh",
]


class RustupUpdateTests(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        self.root = Path(self.temp_dir.name)
        self.home = self.root / "home"
        self.project = self.root / "project"
        self.project_bin = self.project / "bin"
        self.cargo_bin = self.home / ".cargo" / "bin"
        self.local_bin = self.home / ".local" / "bin"
        self.log = self.root / "calls.jsonl"
        self.home.mkdir(parents=True)
        self.project_bin.mkdir(parents=True)
        self.cargo_bin.mkdir(parents=True)
        self.local_bin.mkdir(parents=True)
        self.project.joinpath("Cargo.toml").write_text("[package]\nname = 'project'\n")
        self.project.joinpath("rust-toolchain.toml").write_text(
            "[toolchain]\nchannel = 'nightly-2024-01-01'\n"
        )
        self.home.joinpath(".cargo").joinpath("config.toml").write_text(
            "[build]\ntarget-dir = 'global-target'\n"
        )
        rustup = self.cargo_bin / "rustup"
        rustup.write_text(
            "#!/bin/sh\n"
            '"$TEST_PYTHON" -c \'import json, os, sys; print(json.dumps({'
            '"args": sys.argv[2:], '
            '"cwd": os.getcwd(), '
            '"cargo_home": os.environ.get("CARGO_HOME"), '
            '"rustup_home": os.environ.get("RUSTUP_HOME"), '
            '"install_root": os.environ.get("CARGO_INSTALL_ROOT"), '
            '"toolchain": os.environ.get("RUSTUP_TOOLCHAIN", "<unset>"), '
            '"path": os.environ.get("PATH")'
            '}))\' "rustup" "$@" >> "$CALL_LOG"\n'
            'exit "${RUSTUP_EXIT:-0}"\n'
        )
        rustup.chmod(0o755)
        self._write_stub(self.project_bin / "rustup", "exit 71")

    def _write_stub(self, path, body):
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)

    def tearDown(self):
        self.temp_dir.cleanup()

    def _env(self, **extra):
        return {
            "HOME": str(self.home),
            "PATH": os.pathsep.join([str(self.project_bin), "/usr/bin", "/bin", "/usr/sbin", "/sbin"]),
            "CALL_LOG": str(self.log),
            "TEST_PYTHON": sys.executable,
            "CARGO_HOME": str(self.project / "cargo-home"),
            "RUSTUP_HOME": str(self.project / "rustup-home"),
            "CARGO_INSTALL_ROOT": str(self.project / "install-root"),
            "RUSTUP_TOOLCHAIN": "project-toolchain",
            **extra,
        }

    def _calls(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    def test_updates_only_stable_with_isolated_environment(self):
        result = subprocess.run(
            [str(RUSTUP_UPDATE)],
            cwd=self.project,
            env=self._env(),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self._calls()
        self.assertEqual(len(calls), 1)
        call = calls[0]
        self.assertEqual(call["args"], ["update", "stable"])
        self.assertEqual(call["cwd"], str(self.home.resolve()))
        self.assertEqual(call["cargo_home"], str(self.home / ".cargo"))
        self.assertEqual(call["rustup_home"], str(self.home / ".rustup"))
        self.assertEqual(call["install_root"], str(self.home / ".cargo"))
        self.assertEqual(call["toolchain"], "<unset>")
        self.assertTrue(call["path"].startswith(f"{self.cargo_bin}:{self.local_bin}:"))
        self.assertEqual(
            self.project.joinpath("rust-toolchain.toml").read_text(),
            "[toolchain]\nchannel = 'nightly-2024-01-01'\n",
        )

    def test_preserves_nonzero_rustup_status(self):
        result = subprocess.run(
            [str(RUSTUP_UPDATE)],
            cwd=self.project,
            env=self._env(RUSTUP_EXIT="17"),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 17)
        self.assertEqual(len(self._calls()), 1)

    def test_reports_missing_rustup(self):
        (self.cargo_bin / "rustup").unlink()
        result = subprocess.run(
            [str(RUSTUP_UPDATE)],
            cwd=self.project,
            env=self._env(),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("rustup is not installed", result.stderr)
        self.assertFalse(self.log.exists())

    def test_rejects_arguments_and_prints_help(self):
        bad = subprocess.run(
            [str(RUSTUP_UPDATE), "nightly"],
            cwd=self.project,
            env=self._env(),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(bad.returncode, 2)
        help_result = subprocess.run(
            [str(RUSTUP_UPDATE), "--help"],
            cwd=self.project,
            env=self._env(),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(help_result.returncode, 0)
        self.assertIn("Usage:", help_result.stdout)


class RustUpdateWrapperTests(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        self.root = Path(self.temp_dir.name)
        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir()
        shutil.copy2(RUST_WRAPPER, self.bin_dir / "dotfiles-rust-update")
        self.log = self.root / "order.log"
        rust_helper = self.bin_dir / "dotfiles-rustup-update"
        rust_helper.write_text(
            "#!/bin/sh\n"
            'printf "rustup\\n" >> "$ORDER_LOG"\n'
            'exit "${RUSTUP_EXIT:-0}"\n'
        )
        rust_helper.chmod(0o755)
        cli_helper = self.bin_dir / "dotfiles-cli-update"
        cli_helper.write_text(
            "#!/bin/sh\n"
            'printf "cli %s\\n" "$*" >> "$ORDER_LOG"\n'
        )
        cli_helper.chmod(0o755)

    def tearDown(self):
        self.temp_dir.cleanup()

    def _run(self, *args, **extra_env):
        env = {
            "HOME": str(self.root),
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "ORDER_LOG": str(self.log),
            **extra_env,
        }
        return subprocess.run(
            [str(self.bin_dir / "dotfiles-rust-update"), *args],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_default_runs_rust_then_cli(self):
        result = self._run()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log.read_text().splitlines(), ["rustup", "cli "])

    def test_tools_mode_runs_only_cli(self):
        result = self._run("tools")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log.read_text().splitlines(), ["cli "])
        self.assertNotIn("--force", RUST_WRAPPER.read_text())

    def test_rust_failure_stops_before_cli_and_propagates_status(self):
        result = self._run("all", RUSTUP_EXIT="23")
        self.assertEqual(result.returncode, 23)
        self.assertEqual(self.log.read_text().splitlines(), ["rustup"])

    def test_rejects_unknown_mode_and_lists_help(self):
        bad = self._run("--list")
        self.assertEqual(bad.returncode, 2)
        self.assertIn("Usage:", bad.stderr)
        help_result = self._run("--help")
        self.assertEqual(help_result.returncode, 0)
        self.assertIn("Usage:", help_result.stdout)


class ShellSyntaxTests(unittest.TestCase):
    def test_bash_helper_syntax(self):
        for helper in SHELL_HELPERS:
            result = subprocess.run(
                ["bash", "-n", str(helper)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, f"{helper}: {result.stderr}")

    @unittest.skipUnless(shutil.which("zsh"), "zsh is unavailable")
    def test_zsh_config_syntax(self):
        for filename in (".zshenv", ".zprofile", ".zshrc"):
            result = subprocess.run(
                ["zsh", "-n", str(ROOT / filename)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, f"{filename}: {result.stderr}")


if __name__ == "__main__":
    unittest.main()
