import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("zsh"), "zsh is unavailable")
class ZshWorkflowTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.zsh = shutil.which("zsh")
        self.home = self.root / "home"
        self.home.mkdir()
        self.zdotdir = self.root / "zdot"
        self.zdotdir.mkdir()
        self.stub_dir = self.root / "stubs"
        self.stub_dir.mkdir()
        self.sysbin = self.root / "sysbin"
        self.sysbin.mkdir()
        for name in (
            "sh", "bash", "env", "cat", "grep", "sed", "awk", "sort", "uniq",
            "wc", "head", "tail", "ls", "rm", "cp", "mv", "mkdir", "rmdir",
            "chmod", "readlink", "stat", "date", "find", "dirname", "basename",
            "tr", "cut", "id", "uname", "git", "vi", "vim", "nvim", "less",
            "stty", "tput", "locale", "ps",
        ):
            source = shutil.which(name)
            if source:
                (self.sysbin / name).symlink_to(os.path.realpath(source))
        self.log = self.root / "order.log"
        self.base_path = os.pathsep.join([str(self.stub_dir), str(self.sysbin)])
        self.state_dir = self.home / ".local/state/dotfiles"
        self.local_bin = self.home / ".local/bin"
        self.checkout = self.root / "checkout"
        self.checkout_bin = self.checkout / "bin"
        self.checkout_bin.mkdir(parents=True)
        self.checkout.joinpath(".config/mise/conf.d").mkdir(parents=True)
        for relative in (
            ".zshrc",
            ".config/mise/conf.d/00-dotfiles.toml",
            "bin/dotfiles-mise-lib.sh",
            "bin/dotfiles-cli-update",
            "bin/dotfiles-rustup-update",
        ):
            destination = self.checkout / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / relative, destination)
            if relative.startswith("bin/dotfiles-"):
                destination.chmod(0o755)
        (self.zdotdir / ".zshrc").symlink_to(self.checkout / ".zshrc")

    def tearDown(self):
        self.temp.cleanup()

    def write_stub(self, directory, name, body):
        path = Path(directory) / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)
        return path

    def set_profile_marker(self, value):
        self.state_dir.mkdir(parents=True, exist_ok=True)
        (self.state_dir / "profile").write_text(value + "\n")

    def install_owned_helper(self, name, body):
        self.checkout_bin.mkdir(parents=True, exist_ok=True)
        target = self.checkout_bin / name
        target.write_text("#!/bin/sh\n" + body + "\n")
        target.chmod(0o755)
        self.local_bin.mkdir(parents=True, exist_ok=True)
        link = self.local_bin / name
        if link.exists() or link.is_symlink():
            link.unlink()
        link.symlink_to(target)
        return link, target

    def write_manifest(self, names):
        self.state_dir.mkdir(parents=True, exist_ok=True)
        home_phys = self.home.resolve()
        lines = [str(home_phys / ".local/bin" / name) for name in names]
        (self.state_dir / "managed-links.tsv").write_text("\n".join(lines) + "\n")

    def run_zsh(self, command, env=None):
        environment = {
            "HOME": str(self.home),
            "ZDOTDIR": str(self.zdotdir),
            "PATH": self.base_path,
            "ORDER_LOG": str(self.log),
            "TERM": "dumb",
        }
        if env:
            environment.update(env)
        return subprocess.run(
            [self.zsh, "-d", "-i", "-c", command],
            cwd=self.root,
            env=environment,
            capture_output=True,
            text=True,
            check=False,
            timeout=30,
        )

    def test_update_functions_call_helpers_and_propagate_statuses(self):
        self.set_profile_marker("full")
        self.install_owned_helper(
            "dotfiles-rustup-update",
            'printf "rustup\\n" >> "$ORDER_LOG"\nexit "${RUST_HELPER_EXIT:-0}"',
        )
        self.install_owned_helper(
            "dotfiles-cli-update",
            'printf "cli %s\\n" "$*" >> "$ORDER_LOG"\nexit "${CLI_HELPER_EXIT:-0}"',
        )
        self.write_manifest(["dotfiles-rustup-update", "dotfiles-cli-update"])
        self.write_stub(
            self.stub_dir,
            "rustup-report",
            'printf "report\\n" >> "$ORDER_LOG"',
        )
        result = self.run_zsh(
            "update_rust; r1=$?; update_tools --dry-run; r2=$?; update_rust_tools; r3=$?; "
            'print -r -- "$r1 $r2 $r3"'
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "0 0 0")
        self.assertEqual(
            self.log.read_text().splitlines(),
            ["rustup", "cli --dry-run", "cli "],
        )
        self.log.unlink()
        result = self.run_zsh(
            "update_rust; print -r -- $?; update_tools; print -r -- $?; update_rust_tools; print -r -- $?",
            env={"RUST_HELPER_EXIT": "12", "CLI_HELPER_EXIT": "13"},
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        statuses = result.stdout.strip().splitlines()[-3:]
        self.assertEqual(statuses, ["12", "13", "13"])
        self.assertNotIn("report", self.log.read_text())

    def test_minimal_profile_skips_unconfigured_developer_steps(self):
        result = self.run_zsh(
            "update_rust; a=$?; update_tools; b=$?; update_rust_tools; c=$?; "
            'print -r -- "$a $b $c"; alias la; command -v mise || true'
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.strip().splitlines()
        self.assertEqual(lines[-2], "0 0 0")
        self.assertEqual(lines[-1], "la='ls -la'")
        self.set_profile_marker("minimal")
        result = self.run_zsh(
            "update_rust; a=$?; update_tools; b=$?; update_rust_tools; c=$?; "
            'print -r -- "$a $b $c"'
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "0 0 0")
        self.assertEqual(result.stderr, "")

    def test_legacy_manifest_without_marker_selects_full_profile(self):
        self.install_owned_helper(
            "dotfiles-rustup-update",
            'printf "rustup\\n" >> "$ORDER_LOG"',
        )
        self.install_owned_helper(
            "dotfiles-cli-update",
            'printf "cli %s\\n" "$*" >> "$ORDER_LOG"',
        )
        self.write_manifest(["dotfiles-rustup-update", "dotfiles-cli-update"])
        result = self.run_zsh("update_rust; update_tools --dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.log.read_text().splitlines(),
            ["rustup", "cli --dry-run"],
        )
        (self.state_dir / "managed-links.tsv").write_text(
            str(self.home.resolve() / ".zshrc") + "\n"
        )
        self.log.unlink()
        result = self.run_zsh("update_rust; update_tools")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.log.exists())

    def test_full_profile_reports_missing_broken_or_foreign_helpers(self):
        self.set_profile_marker("full")
        result = self.run_zsh(
            "update_rust; r1=$?; update_tools; r2=$?; print -r -- \"$r1 $r2\""
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1 1")
        self.assertIn("helper is missing, broken, or not executable", result.stderr)
        self.assertIn("dotfiles-rustup-update", result.stderr)
        self.assertIn("dotfiles-cli-update", result.stderr)

        self.local_bin.mkdir(parents=True, exist_ok=True)
        for name in ("dotfiles-rustup-update", "dotfiles-cli-update"):
            path = self.local_bin / name
            path.write_text("#!/bin/sh\nexit 0\n")
            path.chmod(0o755)
        result = self.run_zsh(
            "update_rust; r1=$?; update_tools; r2=$?; print -r -- \"$r1 $r2\""
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1 1")
        self.assertIn("helper is missing, broken, or not executable", result.stderr)

        foreign = self.root / "other/bin/dotfiles-cli-update"
        foreign.parent.mkdir(parents=True)
        foreign.write_text("#!/bin/sh\nexit 0\n")
        foreign.chmod(0o755)
        link = self.local_bin / "dotfiles-cli-update"
        link.unlink()
        link.symlink_to(foreign)
        self.install_owned_helper("dotfiles-rustup-update", "exit 0")
        self.write_manifest(["dotfiles-rustup-update"])
        result = self.run_zsh("update_rust; r1=$?; update_tools; r2=$?; print -r -- \"$r1 $r2\"")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "0 1")
        self.assertIn("helper is missing, broken, or not executable", result.stderr)

        broken_target = self.root / "missing/bin/dotfiles-rustup-update"
        link = self.local_bin / "dotfiles-rustup-update"
        link.unlink()
        link.symlink_to(broken_target)
        result = self.run_zsh("update_rust; print -r -- $?")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1")
        self.assertIn("helper is missing, broken, or not executable", result.stderr)

        _, non_exec_target = self.install_owned_helper(
            "dotfiles-rustup-update", "exit 0"
        )
        non_exec_target.chmod(0o644)
        self.write_manifest(["dotfiles-rustup-update"])
        result = self.run_zsh("update_rust; print -r -- $?")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1")
        self.assertIn("helper is missing, broken, or not executable", result.stderr)

    def test_full_profile_wrappers_report_missing_mise_rustup_and_config(self):
        self.set_profile_marker("full")
        self.local_bin.mkdir(parents=True, exist_ok=True)
        for name in ("dotfiles-rustup-update", "dotfiles-cli-update"):
            link = self.local_bin / name
            link.symlink_to(self.checkout / "bin" / name)
        self.write_manifest(["dotfiles-rustup-update", "dotfiles-cli-update"])
        jq_dir = Path(shutil.which("jq")).parent
        env = {
            "PATH": os.pathsep.join(
                [str(self.stub_dir), str(jq_dir), str(self.sysbin)]
            ),
            "DOTFILES_MISE_BIN": str(self.root / "missing-mise"),
        }
        result = self.run_zsh("update_tools; print -r -- $?", env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1")
        self.assertIn("Mise global config fragment is missing", result.stderr)

        fragment = self.home / ".config/mise/conf.d/00-dotfiles.toml"
        fragment.parent.mkdir(parents=True)
        fragment.symlink_to(self.checkout / ".config/mise/conf.d/00-dotfiles.toml")
        result = self.run_zsh("update_tools; print -r -- $?", env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1")
        self.assertIn("mise is not installed", result.stderr)

        result = self.run_zsh("update_rust; print -r -- $?", env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1")
        self.assertIn("rustup is not installed", result.stderr)

    def test_sau_runs_os_rust_tools_in_order_and_returns_failures(self):
        prefix = (
            'update_system() { printf "system\\n" >> "$ORDER_LOG"; return "${SYSTEM_EXIT:-0}"; }\n'
            'update_rust() { printf "rust\\n" >> "$ORDER_LOG"; return "${RUST_EXIT:-0}"; }\n'
            'update_tools() { printf "tools\\n" >> "$ORDER_LOG"; return "${TOOLS_EXIT:-0}"; }\n'
            'sau; rc=$?; print -r -- "status=$rc"\n'
        )
        scenarios = [
            ({}, ["system", "rust", "tools"], "status=0"),
            ({"SYSTEM_EXIT": "3"}, ["system"], "status=3"),
            ({"RUST_EXIT": "4"}, ["system", "rust"], "status=4"),
            ({"TOOLS_EXIT": "5"}, ["system", "rust", "tools"], "status=5"),
        ]
        for extra_env, expected_log, expected_status in scenarios:
            with self.subTest(extra_env=extra_env):
                self.log.unlink(missing_ok=True)
                result = self.run_zsh(prefix, env=extra_env)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.log.read_text().splitlines(), expected_log)
                self.assertEqual(result.stdout.strip().splitlines()[-1], expected_status)

    def test_full_profile_alias_and_starship_initialization(self):
        self.write_stub(self.stub_dir, "lsd", "exit 0")
        self.write_stub(
            self.stub_dir,
            "starship",
            'printf "starship %s\\n" "$*" >> "$ORDER_LOG"',
        )
        result = self.run_zsh("alias la")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("la='lsd -la'", result.stdout)
        self.assertIn("starship init zsh", self.log.read_text())

    def test_starship_shim_alone_does_not_run_at_startup(self):
        shims = self.home / ".local/share/mise/shims"
        shims.mkdir(parents=True)
        self.write_stub(
            shims,
            "starship",
            'printf "starship %s\\n" "$*" >> "$ORDER_LOG"',
        )
        env = {
            "PATH": os.pathsep.join(
                [str(shims), str(self.stub_dir), "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
            )
        }
        result = self.run_zsh("alias la", env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.log.exists())

    def test_zshenv_prioritizes_mise_shims_and_respects_xdg_data_home(self):
        data_home = self.root / "xdg data"
        shims = data_home / "mise/shims"
        shims.mkdir(parents=True)
        self.write_stub(self.stub_dir, "mise", "exit 0")
        old_bin = self.root / "old-cargo"
        old_bin.mkdir()
        command = (
            f"source '{ROOT / '.zshenv'}'; "
            "print -rl -- $path"
        )
        env = {
            "HOME": str(self.home),
            "PATH": os.pathsep.join(
                [str(old_bin), str(self.stub_dir), str(self.sysbin)]
            ),
            "XDG_DATA_HOME": str(data_home),
        }
        result = subprocess.run(
            [self.zsh, "-f", "-c", command],
            cwd=self.root,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        path_entries = result.stdout.strip().splitlines()
        self.assertEqual(path_entries[0], str(shims))
        self.assertLess(path_entries.index(str(shims)), path_entries.index(str(old_bin)))
        env["XDG_DATA_HOME"] = "relative/data"
        fallback_shims = self.home / ".local/share/mise/shims"
        fallback_shims.mkdir(parents=True)
        result = subprocess.run(
            [self.zsh, "-f", "-c", command],
            cwd=self.root,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[0], str(fallback_shims))
        system_mise_paths = (
            Path("/opt/homebrew/bin/mise"),
            Path("/usr/local/bin/mise"),
            Path("/home/linuxbrew/.linuxbrew/bin/mise"),
            Path("/usr/bin/mise"),
        )
        if not any(path.exists() for path in system_mise_paths):
            env["PATH"] = os.pathsep.join([str(old_bin), str(self.sysbin)])
            result = subprocess.run(
                [self.zsh, "-f", "-c", command],
                cwd=self.root,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn(str(fallback_shims), result.stdout.splitlines())

    def test_full_profile_rejects_helpers_symlinked_to_another_checkout(self):
        self.set_profile_marker("full")
        self.write_manifest(["dotfiles-cli-update", "dotfiles-rustup-update"])
        foreign_checkout = self.root / "foreign-checkout"
        foreign_checkout.joinpath("bin").mkdir(parents=True)
        invoked = self.root / "foreign-helper-invoked"
        for name in ("dotfiles-cli-update", "dotfiles-rustup-update"):
            target = foreign_checkout / "bin" / name
            target.write_text(
                "#!/bin/sh\n"
                f"printf '%s\\n' {name} >> \"$FOREIGN_MARKER\"\n"
                "exit 0\n"
            )
            target.chmod(0o755)
            self.local_bin.mkdir(parents=True, exist_ok=True)
            link = self.local_bin / name
            if link.exists() or link.is_symlink():
                link.unlink()
            link.symlink_to(target)

        result = self.run_zsh(
            "update_tools; a=$?; update_rust; b=$?; print -r -- \"$a $b\"",
            env={"FOREIGN_MARKER": str(invoked)},
        )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1 1")
        self.assertIn("not owned", result.stderr)
        self.assertFalse(invoked.exists())

    def test_full_profile_rejects_helper_reached_through_intermediate_symlink(self):
        self.set_profile_marker("full")
        self.write_manifest(["dotfiles-cli-update", "dotfiles-rustup-update"])
        invoked = self.root / "intermediate-helper-invoked"
        foreign_checkout = self.root / "foreign-checkout"
        foreign_checkout.joinpath("bin").mkdir(parents=True)
        foreign_helper = foreign_checkout / "bin/dotfiles-cli-update"
        foreign_helper.write_text(
            "#!/bin/sh\n"
            "printf '%s\\n' invoked >> \"$FOREIGN_MARKER\"\n"
            "exit 0\n"
        )
        foreign_helper.chmod(0o755)
        alias_dir = self.root / "alias-checkout"
        alias_dir.joinpath("bin").mkdir(parents=True)
        intermediate = alias_dir / "bin/dotfiles-cli-update"
        intermediate.symlink_to(foreign_helper)
        self.local_bin.mkdir(parents=True, exist_ok=True)
        link = self.local_bin / "dotfiles-cli-update"
        link.symlink_to(intermediate)

        result = self.run_zsh(
            "update_tools; print -r -- $?",
            env={"FOREIGN_MARKER": str(invoked)},
        )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1")
        self.assertIn("not owned", result.stderr)
        self.assertFalse(invoked.exists())

    def test_legacy_manifest_without_marker_rejects_foreign_helper(self):
        self.write_manifest(["dotfiles-cli-update", "dotfiles-rustup-update"])
        invoked = self.root / "legacy-foreign-invoked"
        foreign_checkout = self.root / "foreign-checkout"
        foreign_checkout.joinpath("bin").mkdir(parents=True)
        foreign_helper = foreign_checkout / "bin/dotfiles-cli-update"
        foreign_helper.write_text(
            "#!/bin/sh\n"
            "printf '%s\\n' invoked >> \"$FOREIGN_MARKER\"\n"
            "exit 0\n"
        )
        foreign_helper.chmod(0o755)
        self.local_bin.mkdir(parents=True, exist_ok=True)
        (self.local_bin / "dotfiles-cli-update").symlink_to(foreign_helper)

        result = self.run_zsh(
            "update_tools; print -r -- $?",
            env={"FOREIGN_MARKER": str(invoked)},
        )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines()[-1], "1")
        self.assertIn("not owned", result.stderr)
        self.assertFalse(invoked.exists())

    def test_full_profile_helpers_respect_custom_zdotdir_and_xdg_state(self):
        custom_zdot = self.root / "custom zsh dir"
        custom_zdot.mkdir()
        (custom_zdot / ".zshrc").symlink_to(self.checkout / ".zshrc")
        custom_state = self.root / "custom state dir"
        state_dir = custom_state / "dotfiles"
        state_dir.mkdir(parents=True)
        (state_dir / "profile").write_text("full\n")
        link, _ = self.install_owned_helper(
            "dotfiles-cli-update",
            'printf "cli\\n" >> "$ORDER_LOG"',
        )
        home_phys = self.home.resolve()
        (state_dir / "managed-links.tsv").write_text(
            f"{home_phys}/.local/bin/dotfiles-cli-update\n"
        )
        result = self.run_zsh(
            "update_tools",
            env={
                "ZDOTDIR": str(custom_zdot),
                "XDG_STATE_HOME": str(custom_state),
            },
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log.read_text().splitlines(), ["cli"])
        self.assertTrue(link.is_symlink())

    def test_static_shell_workflow_constraints(self):
        zshrc = (ROOT / ".zshrc").read_text()
        new_bash = (ROOT / "new.bash").read_text()
        self.assertEqual(zshrc.count("mise activate zsh"), 1)
        self.assertNotIn("rustup-report", zshrc)
        self.assertNotIn("rustup-report", new_bash)
        self.assertIn("update_rust_tools()", zshrc)


if __name__ == "__main__":
    unittest.main()
