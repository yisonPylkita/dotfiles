import os
import re
import shlex
import shutil
import signal
import stat
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASH = shutil.which("bash")


class SetupConfigTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.home = self.root / "home with spaces"
        self.home.mkdir()
        self.env = os.environ.copy()
        self.env["HOME"] = str(self.home)
        self.env.pop("XDG_CONFIG_HOME", None)
        self.env.pop("XDG_STATE_HOME", None)
        self.env.pop("ZDOTDIR", None)

    def tearDown(self):
        self.temp.cleanup()

    def run_helper(self, *args, env=None, check=True):
        run_env = self.env.copy()
        if env:
            run_env.update(env)
        result = subprocess.run(
            [BASH, str(ROOT / "setup-config.sh"), *args],
            cwd=ROOT,
            env=run_env,
            text=True,
            capture_output=True,
            timeout=30,
            check=False,
        )
        if check and result.returncode != 0:
            self.fail(result.stdout + result.stderr)
        return result

    def hash_failure_env(self, label="hash failure shims"):
        shim_dir = self.root / label
        shim_dir.mkdir(parents=True, exist_ok=True)
        for name in ("shasum", "sha256sum"):
            path = shim_dir / name
            path.write_text("#!/bin/sh\nexit 1\n")
            path.chmod(0o755)
        env = self.env.copy()
        env["PATH"] = str(shim_dir) + os.pathsep + self.env["PATH"]
        return env

    def snapshot_paths(self, paths):
        result = {}
        for path in paths:
            if path.is_symlink():
                result[path] = ("link", os.readlink(path))
            elif path.exists():
                result[path] = ("file", path.read_bytes(), stat.S_IMODE(path.stat().st_mode))
            else:
                result[path] = ("absent",)
        return result

    def test_first_install_and_rerun_are_idempotent(self):
        first = self.run_helper("--gui")
        links = {
            self.home / ".zshrc": ROOT / ".zshrc",
            self.home / ".zshenv": ROOT / ".zshenv",
            self.home / ".zprofile": ROOT / ".zprofile",
            self.home / ".config/zellij/config.kdl": ROOT / ".config/zellij/config.kdl",
            self.home / ".local/bin/zellij-fork": ROOT / "bin/zellij-fork",
            self.home / ".config/nvim/init.vim": ROOT / "nvim/init.vim",
            self.home / ".vimrc": ROOT / "nvim/init.vim",
            self.home / ".config/mise/conf.d/00-dotfiles.toml": (
                ROOT / ".config/mise/conf.d/00-dotfiles.toml"
            ),
            self.home / ".local/bin/dotfiles-cli-install": ROOT / "bin/dotfiles-cli-install",
            self.home / ".local/bin/dotfiles-cli-update": ROOT / "bin/dotfiles-cli-update",
            self.home / ".local/bin/dotfiles-rustup-update": ROOT / "bin/dotfiles-rustup-update",
            self.home / ".local/bin/dotfiles-rust-update": ROOT / "bin/dotfiles-rust-update",
        }
        links[self.home / ".local/bin/rustup-report"] = ROOT / "bin/rustup-report"
        links[self.home / ".local/bin/dotfiles-ai-build"] = ROOT / "bin/dotfiles-ai-build"
        generated = self.home.resolve() / ".config/ai/AGENTS.md"
        links[self.home / ".claude/CLAUDE.md"] = generated
        links[self.home / ".config/opencode/AGENTS.md"] = generated
        skill = ROOT / "ai/skills/system-audit/SKILL.md"
        links[self.home / ".config/opencode/skills/system-audit/SKILL.md"] = skill
        links[self.home / ".claude/skills/system-audit/SKILL.md"] = skill
        links[self.home / ".agents/skills/system-audit/SKILL.md"] = skill
        links[self.home / ".config/opencode/commands/web-debug.md"] = (
            ROOT / "opencode/commands/web-debug.md"
        )
        links[self.home / ".config/opencode/plugins/deepseek-pricing/index.ts"] = (
            ROOT / "opencode/plugins/deepseek-pricing/index.ts"
        )
        links[self.home / ".config/opencode/plugins/deepseek-pricing/schedule.mjs"] = (
            ROOT / "opencode/plugins/deepseek-pricing/schedule.mjs"
        )
        links[self.home / ".config/opencode/plugins/deepseek-pricing/tui.tsx"] = (
            ROOT / "opencode/plugins/deepseek-pricing/tui.tsx"
        )
        for destination, source in links.items():
            self.assertTrue(destination.is_symlink())
            self.assertEqual(os.readlink(destination), str(source))
        self.assertEqual(generated.read_bytes(), (ROOT / "ai/AGENTS.md").read_bytes())
        self.assertNotIn("Backups stored under", first.stdout)
        self.assertTrue((self.home / ".config/ghostty/config.ghostty").is_symlink())

        local_files = [
            self.home / ".zsh_local",
            self.home / ".zshenv_local",
            self.home / ".config/dotfiles/setup.local.bash",
        ]
        for path in local_files:
            self.assertTrue(path.is_file())
            self.assertFalse(path.is_symlink())
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
            self.assertEqual(path.read_bytes(), b"")

        seed_files = [
            (self.home / ".config/cd4a/config.json", ROOT / ".config/cd4a/config.json"),
        ]
        for destination, source in seed_files:
            self.assertTrue(destination.is_file())
            self.assertFalse(destination.is_symlink())
            self.assertEqual(destination.read_bytes(), source.read_bytes())
            self.assertEqual(stat.S_IMODE(destination.stat().st_mode), 0o600)

        second = self.run_helper("--gui")
        self.assertNotIn("Backups stored under", second.stdout)
        self.assertEqual(os.readlink(self.home / ".zshrc"), str(ROOT / ".zshrc"))

    def test_default_install_is_minimal(self):
        result = self.run_helper()
        self.assertNotIn("Backups stored under", result.stdout)
        self.assertTrue((self.home / ".zshrc").is_symlink())
        self.assertTrue((self.home / ".zshenv").is_symlink())
        self.assertTrue((self.home / ".zprofile").is_symlink())
        self.assertTrue((self.home / ".zsh_local").is_file())
        self.assertFalse((self.home / ".vimrc").exists())
        self.assertFalse((self.home / ".config/nvim").exists())
        self.assertFalse((self.home / ".config/zellij").exists())
        self.assertFalse((self.home / ".config/ghostty").exists())
        self.assertFalse((self.home / ".config/ai").exists())
        self.assertFalse((self.home / ".claude").exists())
        self.assertFalse((self.home / ".codex").exists())
        self.assertFalse((self.home / ".pi").exists())
        self.assertFalse((self.home / ".config/cd4a").exists())
        self.assertFalse((self.home / ".config/opencode").exists())
        self.assertFalse((self.home / ".config/mise").exists())
        self.assertFalse((self.home / ".local/bin/dotfiles-cli-update").exists())
        self.assertFalse((self.home / ".local/bin/dotfiles-cli-install").exists())
        self.assertFalse((self.home / ".local/bin/dotfiles-rustup-update").exists())
        self.assertFalse((self.home / ".local/bin/dotfiles-rust-update").exists())

    def test_stale_managed_links_are_pruned(self):
        stale = self.home / ".config/removed-shell/config"
        stale.parent.mkdir(parents=True)
        stale.symlink_to(ROOT / ".config/removed-shell/config")
        old_binstall = self.home / ".local/bin/cargo-binstall-latest"
        old_binstall.parent.mkdir(parents=True)
        old_binstall.symlink_to(ROOT / "bin/cargo-binstall-latest")
        unrelated = self.home / ".config/ai/custom-link"
        unrelated.parent.mkdir(parents=True)
        unrelated.symlink_to(ROOT / ".zshenv")
        manifest = self.home / ".local/state/dotfiles/managed-links.tsv"
        manifest.parent.mkdir(parents=True)
        manifest.write_text(f"{stale}\n{old_binstall}\n")

        self.run_helper()

        self.assertFalse(stale.is_symlink())
        self.assertFalse(old_binstall.is_symlink())
        self.assertTrue(unrelated.is_symlink())
        current = manifest.read_text().splitlines()
        self.assertNotIn(str(stale.resolve()), current)
        self.assertIn(str(self.home.resolve() / ".zshrc"), current)

    def test_absolute_mise_config_dir_is_respected(self):
        mise_config = self.root / "mise config"
        result = self.run_helper(
            "--gui",
            env={"MISE_CONFIG_DIR": str(mise_config)},
        )
        self.assertNotIn("Backups stored under", result.stdout)
        link = mise_config / "conf.d/00-dotfiles.toml"
        self.assertTrue(link.is_symlink())
        self.assertEqual(
            os.readlink(link),
            str(ROOT / ".config/mise/conf.d/00-dotfiles.toml"),
        )
        self.assertFalse((self.home / ".config/mise").exists())

    def test_relative_mise_config_dir_falls_back_to_xdg_config(self):
        self.run_helper("--gui", env={"MISE_CONFIG_DIR": "relative/path"})
        link = self.home / ".config/mise/conf.d/00-dotfiles.toml"
        self.assertTrue(link.is_symlink())
        self.assertFalse((self.root / "relative").exists())

    def test_backup_preserves_bytes_links_and_private_overrides(self):
        config_home = self.home / "config directory"
        zsh_dir = self.home / "zsh directory"
        state_home = self.home / "state directory"
        config_home.mkdir()
        zsh_dir.mkdir()
        state_home.mkdir()
        (config_home / "zellij").mkdir()
        (zsh_dir / ".zshrc").write_bytes(b"old zsh config\n")
        (zsh_dir / ".zshrc").chmod(0o640)
        dangling_target = self.root / "missing target"
        os.symlink(str(dangling_target), config_home / "zellij/config.kdl")
        (self.home / ".vimrc").symlink_to(self.root / "local vimrc file")
        (self.home / ".zsh_local").write_text("private zsh\n")
        (self.home / ".zshenv_local").write_text("private zshenv\n")
        (self.home / ".config/dotfiles").mkdir(parents=True)
        hook = self.home / ".config/dotfiles/setup.local.bash"
        hook.write_text("private hook\n")

        result = self.run_helper(
            "--gui",
            env={
                "XDG_CONFIG_HOME": str(config_home),
                "XDG_STATE_HOME": str(state_home),
                "ZDOTDIR": str(zsh_dir),
            },
        )
        self.assertIn("Backups stored under", result.stdout)
        backup_dir = Path(result.stdout.split("Backups stored under ", 1)[1].strip())
        self.assertTrue(backup_dir.is_dir())
        self.assertEqual(stat.S_IMODE(backup_dir.stat().st_mode), 0o700)

        physical_home = self.home.resolve()
        physical_config = config_home.resolve()
        physical_zsh = zsh_dir.resolve()
        physical_hook = hook.resolve()
        old_zsh = backup_dir / "originals" / str(physical_zsh).lstrip("/") / ".zshrc"
        old_zellij = backup_dir / "originals" / str(physical_config).lstrip("/") / "zellij/config.kdl"
        old_vimrc = backup_dir / "originals" / str(physical_home).lstrip("/") / ".vimrc"
        old_local = backup_dir / "private" / str(physical_home).lstrip("/") / ".zsh_local"
        old_zshenv_local = backup_dir / "private" / str(physical_home).lstrip("/") / ".zshenv_local"
        old_hook = backup_dir / "private" / str(physical_hook).lstrip("/")
        self.assertEqual(old_zsh.read_bytes(), b"old zsh config\n")
        self.assertEqual(stat.S_IMODE(old_zsh.stat().st_mode), 0o600)
        self.assertTrue(old_zellij.is_symlink())
        self.assertEqual(os.readlink(old_zellij), str(dangling_target))
        self.assertTrue(old_vimrc.is_symlink())
        self.assertEqual(os.readlink(old_vimrc), str(self.root / "local vimrc file"))
        self.assertEqual(old_local.read_text(), "private zsh\n")
        self.assertEqual(stat.S_IMODE(old_local.stat().st_mode), 0o600)
        self.assertEqual(old_zshenv_local.read_text(), "private zshenv\n")
        self.assertEqual(old_hook.read_text(), "private hook\n")
        self.assertEqual((self.home / ".zsh_local").read_text(), "private zsh\n")
        self.assertEqual((self.home / ".zshenv_local").read_text(), "private zshenv\n")
        self.assertEqual(hook.read_text(), "private hook\n")
        self.assertIn(str(physical_zsh / ".zshrc"), (backup_dir / "manifest.tsv").read_text())
        self.assertTrue((zsh_dir / ".zshrc").is_symlink())
        self.assertTrue((config_home / "zellij/config.kdl").is_symlink())

    def test_existing_local_files_are_preserved(self):
        local = self.home / ".zsh_local"
        local.write_text("keep me\n")

        self.run_helper("--gui")
        self.assertEqual(local.read_text(), "keep me\n")

    def test_directory_target_is_refused_before_any_change(self):
        original = self.home / ".zshrc"
        original.write_bytes(b"keep unchanged\n")
        config_home = self.home / "config"
        (config_home / "zellij/config.kdl").mkdir(parents=True)

        result = self.run_helper(
            "--gui",
            env={"XDG_CONFIG_HOME": str(config_home)},
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("refusing to replace directory", result.stderr)
        self.assertEqual(original.read_bytes(), b"keep unchanged\n")
        self.assertFalse((self.home / ".zshenv").exists())
        self.assertFalse((self.home / ".local/state/dotfiles").exists())

    def test_destination_directory_symlink_into_checkout_is_refused(self):
        config_link = self.home / "config-link"
        config_link.symlink_to(ROOT / ".config", target_is_directory=True)
        result = self.run_helper(
            "--gui",
            env={"XDG_CONFIG_HOME": str(config_link)},
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("resolves inside the checkout", result.stderr)
        self.assertFalse((self.home / ".zshrc").exists())

    def test_fifo_target_is_refused_before_any_change(self):
        original = self.home / ".zshrc"
        original.write_bytes(b"unchanged\n")
        os.mkfifo(self.home / ".vimrc")
        result = self.run_helper("--gui", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("refusing to replace non-file", result.stderr)
        self.assertEqual(original.read_bytes(), b"unchanged\n")
        self.assertFalse((self.home / ".zshenv").exists())

    def test_failed_restoration_keeps_the_original_backup(self):
        original = self.home.resolve() / ".zshrc"
        original.write_bytes(b"irreplaceable configuration\n")
        original.chmod(0o640)
        shim_dir = self.root / "restore failure"
        shim_dir.mkdir()
        real_mv = shutil.which("mv")
        (shim_dir / "mv").write_text(
            "#!/bin/sh\n"
            'case "$1" in */originals/*) exit 75;; esac\n'
            f"exec {shlex.quote(real_mv)} \"$@\"\n"
        )
        (shim_dir / "ln").write_text("#!/bin/sh\nexit 76\n")
        (shim_dir / "mv").chmod(0o755)
        (shim_dir / "ln").chmod(0o755)
        result = self.run_helper(
            env={"PATH": str(shim_dir) + os.pathsep + self.env["PATH"]},
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("backups retained at", result.stderr)
        backups = list((self.home / ".local/state/dotfiles").glob("dotfiles-setup-*"))
        self.assertEqual(len(backups), 1)
        preserved = backups[0].resolve() / "originals" / str(original).lstrip("/")
        self.assertEqual(preserved.read_bytes(), b"irreplaceable configuration\n")
        manifest = (backups[0] / "manifest.tsv").read_text()
        self.assertIn(f"{original}\t{preserved}\t640\n", manifest)

    def test_ai_instruction_links_replace_existing_files_with_backup(self):
        claude = self.home / ".claude/CLAUDE.md"
        claude.parent.mkdir()
        claude.write_bytes(b"old claude\n")
        local = self.home / ".config/ai/AGENTS.local.md"
        local.parent.mkdir(parents=True)
        local.write_bytes(b"local rules\n")

        result = self.run_helper("--gui")
        self.assertIn("Backups stored under", result.stdout)
        generated = self.home / ".config/ai/AGENTS.md"
        self.assertEqual(
            generated.read_bytes(),
            (ROOT / "ai/AGENTS.md").read_bytes() + b"\nlocal rules\n",
        )
        self.assertTrue(claude.is_symlink())
        self.assertEqual(os.readlink(claude), str(generated.resolve()))
        backup_dir = Path(result.stdout.split("Backups stored under ", 1)[1].strip())
        preserved = backup_dir / "originals" / str(self.home.resolve() / ".claude/CLAUDE.md").lstrip("/")
        self.assertEqual(preserved.read_bytes(), b"old claude\n")

    def test_gui_helper_links_ghostty_config(self):
        config_home = self.home / "config with spaces"
        self.run_helper("--gui", env={"XDG_CONFIG_HOME": str(config_home)})
        ghostty = config_home / "ghostty/config.ghostty"
        self.assertTrue(ghostty.is_symlink())
        self.assertEqual(os.readlink(ghostty), str(ROOT / ".config/ghostty/config.ghostty"))
        self.assertFalse((config_home / "alacritty").exists())

    def test_link_failure_rolls_back_prior_links_and_original_modes(self):
        (self.home / ".zshrc").write_bytes(b"original\n")
        (self.home / ".zshrc").chmod(0o640)
        dangling = self.root / "dangling zshenv"
        (self.home / ".zshenv").symlink_to(dangling)
        shim_dir = self.root / "shim"
        shim_dir.mkdir()
        count_file = self.root / "ln-count"
        real_ln = shutil.which("ln")
        shim = shim_dir / "ln"
        shim.write_text(
            "#!/bin/sh\n"
            "count=0\n"
            "if [ -f \"$LN_COUNT_FILE\" ]; then count=$(cat \"$LN_COUNT_FILE\"); fi\n"
            "count=$((count + 1))\n"
            "printf '%s' \"$count\" > \"$LN_COUNT_FILE\"\n"
            "if [ \"$count\" -eq 2 ]; then exit 1; fi\n"
            f"exec {shlex.quote(real_ln)} \"$@\"\n"
        )
        shim.chmod(0o755)

        result = self.run_helper(
            env={
                "PATH": str(shim_dir) + os.pathsep + self.env["PATH"],
                "LN_COUNT_FILE": str(count_file),
            },
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.home / ".zshrc").read_bytes(), b"original\n")
        self.assertEqual(stat.S_IMODE((self.home / ".zshrc").stat().st_mode), 0o640)
        self.assertTrue((self.home / ".zshenv").is_symlink())
        self.assertEqual(os.readlink(self.home / ".zshenv"), str(dangling))
        self.assertFalse((self.home / ".zprofile").exists())
        self.assertFalse((self.home / ".local/state/dotfiles").exists())

    def test_term_signal_rolls_back_completed_link(self):
        (self.home / ".zshrc").write_bytes(b"original before signal\n")
        shim_dir = self.root / "signal shim"
        shim_dir.mkdir()
        ready = self.root / "ln-ready"
        release = self.root / "ln-release"
        real_ln = shutil.which("ln")
        shim = shim_dir / "ln"
        shim.write_text(
            "#!/bin/sh\n"
            f"printf ready > {shlex.quote(str(ready))}\n"
            f"while [ ! -e {shlex.quote(str(release))} ]; do sleep 0.02; done\n"
            f"exec {shlex.quote(real_ln)} \"$@\"\n"
        )
        shim.chmod(0o755)
        run_env = self.env.copy()
        run_env["PATH"] = str(shim_dir) + os.pathsep + self.env["PATH"]
        process = subprocess.Popen(
            [BASH, str(ROOT / "setup-config.sh")],
            cwd=ROOT,
            env=run_env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline and not ready.exists() and process.poll() is None:
            time.sleep(0.02)
        self.assertTrue(ready.exists())
        process.send_signal(signal.SIGTERM)
        release.touch()
        stdout, stderr = process.communicate(timeout=10)
        self.assertNotEqual(process.returncode, 0, stdout + stderr)
        self.assertEqual((self.home / ".zshrc").read_bytes(), b"original before signal\n")
        self.assertFalse((self.home / ".zshenv").exists())

    def test_profile_marker_tracks_selected_profile(self):
        marker = self.home / ".local/state/dotfiles/profile"
        self.run_helper()
        self.assertEqual(marker.read_text(), "minimal\n")
        self.assertEqual(stat.S_IMODE(marker.stat().st_mode), 0o600)
        self.run_helper("--gui")
        self.assertEqual(marker.read_text(), "full\n")
        self.run_helper()
        self.assertEqual(marker.read_text(), "minimal\n")

    def test_full_setup_refuses_unrelated_mise_fragment_without_changes(self):
        fragment = self.home / ".config/mise/conf.d/00-dotfiles.toml"
        fragment.parent.mkdir(parents=True)
        fragment.write_text("foreign fragment\n")
        result = self.run_helper("--gui", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("refusing to replace unrelated existing Mise fragment", result.stderr)
        self.assertEqual(fragment.read_text(), "foreign fragment\n")
        self.assertFalse((self.home / ".zshrc").exists())
        self.assertFalse((self.home / ".local/state/dotfiles").exists())

        fragment.unlink()
        foreign = self.root / "foreign-mise.toml"
        foreign.write_text("foreign symlink target\n")
        fragment.symlink_to(foreign)
        result = self.run_helper("--gui", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("refusing to replace unrelated existing Mise fragment", result.stderr)
        self.assertTrue(fragment.is_symlink())
        self.assertEqual(os.readlink(fragment), str(foreign))
        self.assertFalse((self.home / ".zshrc").exists())

    def test_rollback_removes_owned_links_restores_backups_and_is_idempotent(self):
        zshrc = self.home / ".zshrc"
        zshrc.write_bytes(b"original zsh config\n")
        zshrc.chmod(0o640)
        external_vimrc = self.root / "external-vimrc"
        external_vimrc.write_text("external vim config\n")
        (self.home / ".vimrc").symlink_to(external_vimrc)
        unrelated = self.home / ".config/zellij/custom.kdl"
        unrelated.parent.mkdir(parents=True)
        unrelated.write_text("keep unrelated\n")
        cargo_bin = self.home / ".cargo/bin"
        cargo_bin.mkdir(parents=True)
        cargo_tool = cargo_bin / "cargo"
        cargo_tool.write_text("#!/bin/sh\necho cargo\n")
        cargo_tool.chmod(0o755)
        cargo_config = self.home / ".cargo/config.toml"
        cargo_config.write_text("[net]\noffline = true\n")
        project = self.root / "project"
        project.mkdir()
        project_files = {
            "mise.toml": '[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n',
            "mise.lock": "# lock\n",
            "rust-toolchain.toml": '[toolchain]\nchannel = "pinned"\n',
        }
        for name, content in project_files.items():
            (project / name).write_text(content)

        self.run_helper("--gui")
        manifest = self.home / ".local/state/dotfiles/managed-links.tsv"
        marker = self.home / ".local/state/dotfiles/profile"
        self.assertTrue(manifest.is_file())
        self.assertEqual(marker.read_text(), "full\n")
        self.assertTrue((self.home / ".zshenv").is_symlink())
        self.assertTrue((self.home / ".local/bin/dotfiles-cli-update").is_symlink())
        self.assertTrue((self.home / ".config/mise/conf.d/00-dotfiles.toml").is_symlink())

        (self.home / ".zshenv").unlink()
        (self.home / ".zshenv").write_text("preserve replacement file\n")
        cli_link = self.home / ".local/bin/dotfiles-cli-update"
        cli_link.unlink()
        cli_link.symlink_to(Path("/bin/true"))

        first = self.run_helper("--rollback")
        self.assertIn("Rollback complete", first.stdout)
        self.assertEqual(zshrc.read_bytes(), b"original zsh config\n")
        self.assertEqual(stat.S_IMODE(zshrc.stat().st_mode), 0o640)
        self.assertFalse(zshrc.is_symlink())
        self.assertTrue((self.home / ".vimrc").is_symlink())
        self.assertEqual(os.readlink(self.home / ".vimrc"), str(external_vimrc))
        self.assertEqual((self.home / ".zshenv").read_text(), "preserve replacement file\n")
        self.assertTrue(cli_link.is_symlink())
        self.assertEqual(os.readlink(cli_link), "/bin/true")
        self.assertFalse((self.home / ".zprofile").exists())
        self.assertFalse((self.home / ".config/zellij/config.kdl").exists())
        self.assertFalse((self.home / ".config/mise/conf.d/00-dotfiles.toml").exists())
        self.assertFalse((self.home / ".config/ghostty/config.ghostty").exists())
        self.assertFalse(manifest.exists())
        self.assertFalse(marker.exists())
        self.assertEqual(unrelated.read_text(), "keep unrelated\n")
        self.assertEqual(cargo_tool.read_text(), "#!/bin/sh\necho cargo\n")
        self.assertEqual(cargo_config.read_text(), "[net]\noffline = true\n")
        for name, content in project_files.items():
            self.assertEqual((project / name).read_text(), content)
        backups = list((self.home / ".local/state/dotfiles").glob("dotfiles-setup-*"))
        self.assertEqual(len(backups), 1)

        snapshot_paths = [
            zshrc,
            self.home / ".vimrc",
            self.home / ".zshenv",
            cli_link,
            unrelated,
        ]
        before = {
            path: (
                os.readlink(path) if path.is_symlink() else path.read_bytes()
            )
            for path in snapshot_paths
        }
        second = self.run_helper("--rollback")
        self.assertIn("No recorded dotfiles rollback operation found", second.stdout)
        self.assertNotIn("Rollback complete", second.stdout)
        for path in snapshot_paths:
            value = os.readlink(path) if path.is_symlink() else path.read_bytes()
            self.assertEqual(value, before[path])

    def test_rollback_restores_custom_paths_and_backups(self):
        config_home = self.root / "custom config"
        state_home = self.root / "custom state"
        zsh_dir = self.root / "custom zsh"
        mise_config = self.root / "custom mise"
        config_home.mkdir()
        state_home.mkdir()
        zsh_dir.mkdir()
        mise_config.mkdir()
        original = zsh_dir / ".zshrc"
        original.write_bytes(b"custom original\n")
        original.chmod(0o600)
        env = {
            "XDG_CONFIG_HOME": str(config_home),
            "XDG_STATE_HOME": str(state_home),
            "ZDOTDIR": str(zsh_dir),
            "MISE_CONFIG_DIR": str(mise_config),
        }
        self.run_helper("--gui", env=env)
        self.assertEqual((state_home / "dotfiles/profile").read_text(), "full\n")
        self.assertTrue((mise_config / "conf.d/00-dotfiles.toml").is_symlink())
        self.assertTrue(original.is_symlink())
        self.run_helper("--rollback", env=env)
        self.assertEqual(original.read_bytes(), b"custom original\n")
        self.assertEqual(stat.S_IMODE(original.stat().st_mode), 0o600)
        self.assertFalse((mise_config / "conf.d/00-dotfiles.toml").exists())
        self.assertFalse((state_home / "dotfiles/profile").exists())
        self.assertFalse((state_home / "dotfiles/managed-links.tsv").exists())

    def test_rollback_validates_recorded_backup_before_unlinking_target(self):
        home_phys = self.home.resolve()
        zshrc = home_phys / ".zshrc"
        zshrc.write_bytes(b"valid original restore\n")
        zshrc.chmod(0o640)
        zshenv = home_phys / ".zshenv"
        zshenv.write_text("keep other original\n")
        self.run_helper("--gui")

        state_dir = home_phys / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        links_file = operation_dir / "links.tsv"
        rows = links_file.read_text().splitlines()
        backup_dirs = list(state_dir.glob("dotfiles-setup-*"))
        self.assertEqual(len(backup_dirs), 1)
        backup = backup_dirs[0] / "originals" / str(zshrc).lstrip("/")
        self.assertTrue(backup.is_file())
        tampered = []
        changed = False
        for row in rows:
            fields = row.split("\t")
            if fields[1] == str(zshrc):
                fields[4] = "-" if fields[4] != "-" else "600"
                fields[3] = str(backup_dirs[0] / "originals" / "wrong")
                changed = True
            tampered.append("\t".join(fields))
        self.assertTrue(changed)
        links_file.write_text("\n".join(tampered) + "\n")

        result = self.run_helper("--rollback", check=False)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("rollback encountered failures", result.stderr)
        self.assertIn("ambiguous", result.stderr)
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))
        self.assertEqual(zshenv.read_text(), "keep other original\n")
        self.assertTrue(backup.is_file())
        self.assertTrue(links_file.is_file())
        self.assertTrue((state_dir / "profile").is_file())

    def test_rollback_invalid_record_leaves_ambiguous_state_untouched(self):
        self.run_helper("--gui")
        state_dir = self.home.resolve() / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        (operation_dir / "previous-state.tsv").write_text("manifest\tabsent\n")
        manifest = state_dir / "managed-links.tsv"
        profile = state_dir / "profile"
        zshrc = self.home / ".zshrc"

        result = self.run_helper("--rollback", check=False)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("incomplete rollback previous-state record", result.stderr)
        self.assertTrue(zshrc.is_symlink())
        self.assertTrue(manifest.is_file())
        self.assertTrue(profile.is_file())
        self.assertTrue((operation_dir / "links.tsv").is_file())

    def test_setup_hash_failure_aborts_and_preserves_original_file(self):
        zshrc = self.home / ".zshrc"
        zshrc.write_bytes(b"original file before setup\n")
        zshrc.chmod(0o640)

        result = self.run_helper(
            "--gui",
            env=self.hash_failure_env("setup file hash failure"),
            check=False,
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(zshrc.is_symlink())
        self.assertEqual(zshrc.read_bytes(), b"original file before setup\n")
        self.assertEqual(stat.S_IMODE(zshrc.stat().st_mode), 0o640)
        self.assertFalse(
            (self.home.resolve() / ".local/state/dotfiles/rollback-operation").exists()
        )

    def test_setup_hash_failure_aborts_and_preserves_original_symlink(self):
        external = self.root / "external zshrc"
        external.write_text("external target\n")
        zshrc = self.home / ".zshrc"
        zshrc.symlink_to(external)

        result = self.run_helper(
            "--gui",
            env=self.hash_failure_env("setup link hash failure"),
            check=False,
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(external))
        self.assertEqual(external.read_text(), "external target\n")
        self.assertFalse(
            (self.home.resolve() / ".local/state/dotfiles/rollback-operation").exists()
        )

    def test_rollback_hash_failure_preserves_file_backup_link_and_retry_state(self):
        home_phys = self.home.resolve()
        zshrc = home_phys / ".zshrc"
        zshrc.write_bytes(b"original file before setup\n")
        zshrc.chmod(0o640)
        self.run_helper()
        state_dir = home_phys / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        links_file = operation_dir / "links.tsv"
        manifest = state_dir / "managed-links.tsv"
        profile = state_dir / "profile"
        backup_dir = next(state_dir.glob("dotfiles-setup-*"))
        backup = backup_dir / "originals" / str(zshrc).lstrip("/")
        links_before = links_file.read_bytes()
        state_before = (operation_dir / "previous-state.tsv").read_bytes()
        backup_before = (backup.read_bytes(), stat.S_IMODE(backup.stat().st_mode))
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))

        result = self.run_helper(
            "--rollback",
            env=self.hash_failure_env("rollback file hash failure"),
            check=False,
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))
        self.assertTrue(backup.is_file())
        self.assertEqual(
            (backup.read_bytes(), stat.S_IMODE(backup.stat().st_mode)),
            backup_before,
        )
        self.assertEqual(links_file.read_bytes(), links_before)
        self.assertEqual((operation_dir / "previous-state.tsv").read_bytes(), state_before)
        self.assertTrue(manifest.is_file())
        self.assertTrue(profile.is_file())

        retry = self.run_helper("--rollback")
        self.assertIn("Rollback complete", retry.stdout)
        self.assertFalse(zshrc.is_symlink())
        self.assertEqual(zshrc.read_bytes(), b"original file before setup\n")
        self.assertEqual(stat.S_IMODE(zshrc.stat().st_mode), 0o640)
        self.assertFalse(operation_dir.exists())
        self.assertFalse(manifest.exists())
        self.assertFalse(profile.exists())

    def test_rollback_hash_failure_preserves_symlink_backup_link_and_retry_state(self):
        home_phys = self.home.resolve()
        external = self.root / "external zshrc target"
        external.write_text("external zshrc content\n")
        zshrc = home_phys / ".zshrc"
        zshrc.symlink_to(external)
        self.run_helper()
        state_dir = home_phys / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        links_file = operation_dir / "links.tsv"
        manifest = state_dir / "managed-links.tsv"
        profile = state_dir / "profile"
        backup_dir = next(state_dir.glob("dotfiles-setup-*"))
        backup = backup_dir / "originals" / str(zshrc).lstrip("/")
        links_before = links_file.read_bytes()
        self.assertTrue(backup.is_symlink())
        self.assertEqual(os.readlink(backup), str(external))
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))

        result = self.run_helper(
            "--rollback",
            env=self.hash_failure_env("rollback link hash failure"),
            check=False,
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))
        self.assertTrue(backup.is_symlink())
        self.assertEqual(os.readlink(backup), str(external))
        self.assertTrue((operation_dir / "previous-state.tsv").is_file())
        self.assertEqual(links_file.read_bytes(), links_before)
        self.assertTrue(manifest.is_file())
        self.assertTrue(profile.is_file())

        retry = self.run_helper("--rollback")
        self.assertIn("Rollback complete", retry.stdout)
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(external))
        self.assertFalse(operation_dir.exists())
        self.assertFalse(manifest.exists())
        self.assertFalse(profile.exists())

    def test_rollback_rejects_bare_file_digest_even_when_hashing_fails(self):
        home_phys = self.home.resolve()
        zshrc = home_phys / ".zshrc"
        zshrc.write_bytes(b"original file before setup\n")
        zshrc.chmod(0o640)
        self.run_helper()
        state_dir = home_phys / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        links_file = operation_dir / "links.tsv"
        backup_dir = next(state_dir.glob("dotfiles-setup-*"))
        backup = backup_dir / "originals" / str(zshrc).lstrip("/")
        original_record = links_file.read_bytes()
        tampered_rows = []
        for line in original_record.decode().splitlines():
            fields = line.split("\t")
            if fields[1] == str(zshrc):
                fields[5] = "file:"
            tampered_rows.append("\t".join(fields))
        tampered_record = ("\n".join(tampered_rows) + "\n").encode()
        links_file.write_bytes(tampered_record)
        backup.chmod(0o640)
        backup.write_bytes(b"changed backup contents\n")

        result = self.run_helper(
            "--rollback",
            env=self.hash_failure_env("malformed digest hash failure"),
            check=False,
        )
        setup_retry = self.run_helper(
            env=self.hash_failure_env("malformed digest setup hash failure"),
            check=False,
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("digest", result.stderr.lower())
        self.assertNotEqual(setup_retry.returncode, 0)
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))
        self.assertEqual(backup.read_bytes(), b"changed backup contents\n")
        self.assertEqual(links_file.read_bytes(), tampered_record)
        self.assertTrue((operation_dir / "previous-state.tsv").is_file())

        links_file.write_bytes(original_record)
        backup.write_bytes(b"original file before setup\n")
        backup.chmod(0o600)
        retry = self.run_helper("--rollback")
        self.assertIn("Rollback complete", retry.stdout)
        self.assertEqual(zshrc.read_bytes(), b"original file before setup\n")
        self.assertFalse(operation_dir.exists())

    def test_rollback_rejects_bare_link_digest_even_when_hashing_fails(self):
        home_phys = self.home.resolve()
        external = self.root / "external link target"
        external.write_text("external target\n")
        zshrc = home_phys / ".zshrc"
        zshrc.symlink_to(external)
        self.run_helper()
        state_dir = home_phys / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        links_file = operation_dir / "links.tsv"
        backup_dir = next(state_dir.glob("dotfiles-setup-*"))
        backup = backup_dir / "originals" / str(zshrc).lstrip("/")
        tampered_rows = []
        for line in links_file.read_text().splitlines():
            fields = line.split("\t")
            if fields[1] == str(zshrc):
                fields[5] = "link:"
            tampered_rows.append("\t".join(fields))
        tampered_record = ("\n".join(tampered_rows) + "\n").encode()
        links_file.write_bytes(tampered_record)

        result = self.run_helper(
            "--rollback",
            env=self.hash_failure_env("malformed link digest hash failure"),
            check=False,
        )
        setup_retry = self.run_helper(
            env=self.hash_failure_env("malformed link digest setup hash failure"),
            check=False,
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("digest", result.stderr.lower())
        self.assertNotEqual(setup_retry.returncode, 0)
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))
        self.assertTrue(backup.is_symlink())
        self.assertEqual(os.readlink(backup), str(external))
        self.assertEqual(links_file.read_bytes(), tampered_record)
        self.assertTrue((operation_dir / "previous-state.tsv").is_file())

    def test_rollback_and_setup_reject_unterminated_links_record_then_retry(self):
        home_phys = self.home.resolve()
        zshrc = home_phys / ".zshrc"
        zshrc.write_bytes(b"original before setup\n")
        zshrc.chmod(0o640)
        self.run_helper()
        state_dir = home_phys / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        links_file = operation_dir / "links.tsv"
        manifest = state_dir / "managed-links.tsv"
        profile = state_dir / "profile"
        backup_dir = next(state_dir.glob("dotfiles-setup-*"))
        backup = backup_dir / "originals" / str(zshrc).lstrip("/")
        original_record = links_file.read_bytes()
        self.assertTrue(original_record.endswith(b"\n"))
        links_file.write_bytes(original_record[:-1])
        unterminated_record = links_file.read_bytes()
        watched = [
            home_phys / ".zshrc",
            home_phys / ".zshenv",
            home_phys / ".zprofile",
            backup,
        ]
        before = self.snapshot_paths(watched)

        result = self.run_helper("--rollback", check=False)
        setup_retry = self.run_helper(check=False)
        after_attempts = self.snapshot_paths(watched)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("incomplete", result.stderr.lower())
        self.assertNotEqual(setup_retry.returncode, 0)
        self.assertEqual(after_attempts, before)
        self.assertEqual(links_file.read_bytes(), unterminated_record)
        self.assertTrue(manifest.is_file())
        self.assertTrue(profile.is_file())
        self.assertTrue((operation_dir / "previous-state.tsv").is_file())

        links_file.write_bytes(original_record)
        retry = self.run_helper("--rollback")
        self.assertIn("Rollback complete", retry.stdout)
        self.assertFalse((home_phys / ".zshrc").is_symlink())
        self.assertEqual((home_phys / ".zshrc").read_bytes(), b"original before setup\n")
        self.assertEqual(stat.S_IMODE((home_phys / ".zshrc").stat().st_mode), 0o640)
        self.assertFalse(operation_dir.exists())
        second = self.run_helper("--rollback")
        self.assertEqual(second.returncode, 0)
        self.assertIn("No recorded dotfiles rollback operation found", second.stdout)

    def test_rollback_and_setup_reject_truncated_partial_last_row(self):
        home_phys = self.home.resolve()
        zshrc = home_phys / ".zshrc"
        zshrc.write_bytes(b"original before setup\n")
        zshrc.chmod(0o640)
        self.run_helper()
        state_dir = home_phys / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        links_file = operation_dir / "links.tsv"
        manifest = state_dir / "managed-links.tsv"
        profile = state_dir / "profile"
        backup_dir = next(state_dir.glob("dotfiles-setup-*"))
        backup = backup_dir / "originals" / str(zshrc).lstrip("/")
        original_record = links_file.read_bytes()
        lines = original_record.splitlines(keepends=True)
        self.assertGreaterEqual(len(lines), 2)
        last_fields = lines[-1].rstrip(b"\n").split(b"\t")
        lines[-1] = last_fields[0] + b"\t" + last_fields[1] + b"\n"
        truncated_record = b"".join(lines)
        links_file.write_bytes(truncated_record)
        watched = [
            home_phys / ".zshrc",
            home_phys / ".zshenv",
            home_phys / ".zprofile",
            backup,
        ]
        before = self.snapshot_paths(watched)

        result = self.run_helper("--rollback", check=False)
        setup_retry = self.run_helper(check=False)

        self.assertNotEqual(result.returncode, 0)
        self.assertNotEqual(setup_retry.returncode, 0)
        self.assertEqual(self.snapshot_paths(watched), before)
        self.assertEqual(links_file.read_bytes(), truncated_record)
        self.assertTrue(manifest.is_file())
        self.assertTrue(profile.is_file())
        self.assertTrue((operation_dir / "previous-state.tsv").is_file())

        links_file.write_bytes(original_record)
        retry = self.run_helper("--rollback")
        self.assertIn("Rollback complete", retry.stdout)
        self.assertEqual((home_phys / ".zshrc").read_bytes(), b"original before setup\n")
        self.assertFalse(operation_dir.exists())

    def test_rollback_allows_genuinely_empty_links_record(self):
        home_phys = self.home.resolve()
        for name in (".zshrc", ".zshenv", ".zprofile"):
            (home_phys / name).symlink_to(ROOT / name)
        self.run_helper()
        state_dir = home_phys / ".local/state/dotfiles"
        operation_dir = state_dir / "rollback-operation"
        self.assertEqual((operation_dir / "links.tsv").read_bytes(), b"")

        result = self.run_helper("--rollback")

        self.assertIn("Rollback complete", result.stdout)
        for name in (".zshrc", ".zshenv", ".zprofile"):
            self.assertTrue((home_phys / name).is_symlink())
            self.assertEqual(os.readlink(home_phys / name), str(ROOT / name))
        self.assertFalse(operation_dir.exists())
        self.assertFalse((state_dir / "managed-links.tsv").exists())
        self.assertFalse((state_dir / "profile").exists())

    def test_write_operation_rows_propagates_failed_write(self):
        script = (ROOT / "setup-config.sh").read_text()
        match = re.search(r"write_operation_rows\(\) \{\n.*?\n\}\n", script, re.DOTALL)
        self.assertIsNotNone(match)
        code = match.group(0) + (
            "\n"
            "op_actions=(create create)\n"
            "op_targets=(/tmp/target-one /tmp/target-two)\n"
            "op_sources=(/tmp/source-one /tmp/source-two)\n"
            "op_backups=(- -)\n"
            "op_modes=(- -)\n"
            "op_digests=(- -)\n"
            "calls=0\n"
            "printf() { calls=$((calls + 1)); if ((calls == 1)); then return 1; fi; return 0; }\n"
            "if ! write_operation_rows >/dev/null; then exit 7; fi\n"
            "exit 0\n"
        )
        result = subprocess.run(
            [BASH, "-c", code],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 7, result.stderr)

    def test_rollback_failure_retains_managed_state_for_retry(self):
        self.run_helper("--gui")
        manifest = self.home / ".local/state/dotfiles/managed-links.tsv"
        marker = self.home / ".local/state/dotfiles/profile"
        shim_dir = self.root / "rollback failure"
        shim_dir.mkdir()
        real_rm = shutil.which("rm")
        (shim_dir / "rm").write_text(
            "#!/bin/sh\n"
            'case "$1" in "-f") exit 77;; esac\n'
            f"exec {shlex.quote(real_rm)} \"$@\"\n"
        )
        (shim_dir / "rm").chmod(0o755)
        result = self.run_helper(
            "--rollback",
            env={"PATH": str(shim_dir) + os.pathsep + self.env["PATH"]},
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("rollback encountered failures", result.stderr)
        self.assertTrue(manifest.is_file())
        self.assertEqual(marker.read_text(), "full\n")
        self.assertTrue((self.home / ".zshrc").is_symlink())
        retry = self.run_helper("--rollback")
        self.assertIn("Rollback complete", retry.stdout)
        self.assertFalse(manifest.exists())
        self.assertFalse(marker.exists())
        self.assertFalse((self.home / ".zshrc").exists())

    def test_rollback_ignores_unrelated_historical_backup_without_recorded_operation(self):
        home_phys = self.home.resolve()
        state_dir = home_phys / ".local/state/dotfiles"
        state_dir.mkdir(parents=True)
        zshrc = home_phys / ".zshrc"
        zshrc.symlink_to(ROOT / ".zshrc")
        manifest = state_dir / "managed-links.tsv"
        manifest.write_text(f"{zshrc}\n")
        zprofile = home_phys / ".zprofile"
        backup_dir = state_dir / "dotfiles-setup-20260101-000000.historical"
        backup = backup_dir / "originals" / str(zprofile).lstrip("/")
        backup.parent.mkdir(parents=True)
        backup.write_text("unrelated historical zprofile\n")
        backup.chmod(0o640)
        historical_manifest = backup_dir / "manifest.tsv"
        historical_manifest.write_text(f"{zprofile}\t{backup}\t640\n")

        result = self.run_helper("--rollback")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(zprofile.exists() or zprofile.is_symlink())
        self.assertEqual(backup.read_text(), "unrelated historical zprofile\n")
        self.assertEqual(historical_manifest.read_text(), f"{zprofile}\t{backup}\t640\n")
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))
        self.assertEqual(manifest.read_text(), f"{zshrc}\n")

    def test_rollback_without_manifest_is_noop_and_preserves_history_twice(self):
        home_phys = self.home.resolve()
        state_dir = home_phys / ".local/state/dotfiles"
        backup_dir = state_dir / "dotfiles-setup-20260101-000000.historical"
        zshrc = home_phys / ".zshrc"
        backup = backup_dir / "originals" / str(zshrc).lstrip("/")
        backup.parent.mkdir(parents=True)
        backup.write_text("historical zshrc\n")
        backup.chmod(0o600)
        historical_manifest = backup_dir / "manifest.tsv"
        historical_manifest.write_text(f"{zshrc}\t{backup}\t600\n")
        expected_manifest = historical_manifest.read_text()

        for attempt in (1, 2):
            result = self.run_helper("--rollback")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertFalse(zshrc.exists() or zshrc.is_symlink())
            self.assertTrue(backup.is_file(), attempt)
            self.assertEqual(backup.read_text(), "historical zshrc\n")
            self.assertEqual(stat.S_IMODE(backup.stat().st_mode), 0o600)
            self.assertEqual(historical_manifest.read_text(), expected_manifest)
            self.assertFalse((state_dir / "managed-links.tsv").exists())
            self.assertFalse((state_dir / "profile").exists())

    def test_rollback_after_full_to_minimal_reverses_recorded_link_changes(self):
        zshrc = self.home / ".zshrc"
        zshrc.write_bytes(b"original zshrc before full setup\n")
        zshrc.chmod(0o640)
        zprofile = self.home / ".zprofile"
        zprofile.symlink_to(ROOT / ".zprofile")

        self.run_helper("--gui")
        self.run_helper()
        self.assertEqual((self.home / ".local/state/dotfiles/profile").read_text(), "minimal\n")
        full_only_links = [
            self.home / ".local/bin/dotfiles-cli-update",
            self.home / ".config/mise/conf.d/00-dotfiles.toml",
        ]
        for link in full_only_links:
            self.assertTrue(link.is_symlink(), link)

        result = self.run_helper("--rollback")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(zshrc.is_symlink())
        self.assertEqual(zshrc.read_bytes(), b"original zshrc before full setup\n")
        self.assertEqual(stat.S_IMODE(zshrc.stat().st_mode), 0o640)
        self.assertTrue(zprofile.is_symlink())
        self.assertEqual(os.readlink(zprofile), str(ROOT / ".zprofile"))
        for link in full_only_links:
            self.assertFalse(link.exists() or link.is_symlink(), link)
        self.assertFalse((self.home / ".local/state/dotfiles/managed-links.tsv").exists())
        self.assertFalse((self.home / ".local/state/dotfiles/profile").exists())

    def test_rollback_preserves_preexisting_symlinks_and_original_state(self):
        home_phys = self.home.resolve()
        zshrc = home_phys / ".zshrc"
        zshrc.symlink_to(ROOT / ".zshrc")
        zprofile = home_phys / ".zprofile"
        zprofile.symlink_to(ROOT / ".zprofile")
        state_dir = home_phys / ".local/state/dotfiles"
        state_dir.mkdir(parents=True)
        manifest = state_dir / "managed-links.tsv"
        manifest.write_text(f"{zshrc}\n")
        profile = state_dir / "profile"
        profile.write_text("minimal\n")
        profile.chmod(0o600)

        self.run_helper("--gui")
        self.assertEqual(profile.read_text(), "full\n")
        self.assertTrue((home_phys / ".zshenv").is_symlink())
        self.assertTrue((home_phys / ".local/bin/dotfiles-cli-update").is_symlink())
        operation_links = state_dir / "rollback-operation/links.tsv"
        recorded_links = operation_links.read_bytes()
        self.run_helper("--gui")
        self.assertEqual(operation_links.read_bytes(), recorded_links)

        result = self.run_helper("--rollback")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(zshrc.is_symlink())
        self.assertEqual(os.readlink(zshrc), str(ROOT / ".zshrc"))
        self.assertTrue(zprofile.is_symlink())
        self.assertEqual(os.readlink(zprofile), str(ROOT / ".zprofile"))
        self.assertFalse((home_phys / ".zshenv").exists())
        self.assertFalse((home_phys / ".local/bin/dotfiles-cli-update").exists())
        self.assertEqual(manifest.read_text(), f"{zshrc}\n")
        self.assertEqual(profile.read_text(), "minimal\n")
        self.assertEqual(stat.S_IMODE(profile.stat().st_mode), 0o600)

    def test_rollback_preserves_user_file_at_replaced_original_and_retries(self):
        zshrc = self.home / ".zshrc"
        zshrc.write_bytes(b"original before setup\n")
        zshrc.chmod(0o640)
        self.run_helper()
        zshrc.unlink()
        zshrc.write_text("user changed after setup\n")
        state_dir = self.home.resolve() / ".local/state/dotfiles"
        backup_dir = next(state_dir.glob("dotfiles-setup-*"))
        backup = backup_dir / "originals" / str(zshrc.resolve()).lstrip("/")

        result = self.run_helper("--rollback", check=False)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("preserving user file at replaced target", result.stderr)
        self.assertIn(str(backup), result.stderr)
        self.assertEqual(zshrc.read_text(), "user changed after setup\n")
        self.assertTrue(backup.is_file())
        self.assertTrue((state_dir / "rollback-operation/links.tsv").is_file())
        self.assertTrue((state_dir / "profile").is_file())

        zshrc.unlink()
        retry = self.run_helper("--rollback")
        self.assertIn("Rollback complete", retry.stdout)
        self.assertFalse(zshrc.is_symlink())
        self.assertEqual(zshrc.read_bytes(), b"original before setup\n")
        self.assertEqual(stat.S_IMODE(zshrc.stat().st_mode), 0o640)
        self.assertFalse((state_dir / "rollback-operation").exists())
        self.assertFalse((state_dir / "managed-links.tsv").exists())
        self.assertFalse((state_dir / "profile").exists())

    def test_rollback_cleanup_failure_preserves_retry_state(self):
        self.run_helper("--gui")
        state_dir = self.home.resolve() / ".local/state/dotfiles"
        zshrc = self.home / ".zshrc"
        operation_dir = state_dir / "rollback-operation"
        manifest = state_dir / "managed-links.tsv"
        profile = state_dir / "profile"
        shim_dir = self.root / "rollback cleanup failure"
        shim_dir.mkdir()
        real_rm = shutil.which("rm")
        (shim_dir / "rm").write_text(
            "#!/bin/sh\n"
            'case "$*" in *rollback-operation*) exit 77;; esac\n'
            f"exec {shlex.quote(real_rm)} \"$@\"\n"
        )
        (shim_dir / "rm").chmod(0o755)

        result = self.run_helper(
            "--rollback",
            env={"PATH": str(shim_dir) + os.pathsep + self.env["PATH"]},
            check=False,
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("rollback encountered failures", result.stderr)
        self.assertIn("cleaning up recorded state", result.stderr)
        self.assertFalse(zshrc.exists() or zshrc.is_symlink())
        self.assertFalse(manifest.exists())
        self.assertFalse(profile.exists())
        self.assertTrue(operation_dir.is_dir())

        retry = self.run_helper("--rollback")
        self.assertIn("Rollback complete", retry.stdout)
        self.assertFalse(operation_dir.exists())
        self.assertFalse(zshrc.exists() or zshrc.is_symlink())


if __name__ == "__main__":
    unittest.main()
