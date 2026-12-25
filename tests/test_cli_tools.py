import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import tomllib

ROOT = Path(__file__).resolve().parents[1]
CONFIG_SOURCE = ROOT / ".config/mise/conf.d/00-dotfiles.toml"
BEHAVIOR_VERSIONS = {"aqua:sharkdp/bat": "0.27.0"}
DEFAULT_VERSION = "1.0.0"

FAKE_MISE = """#!__PYTHON__
import json, os, pathlib, sys
root = pathlib.Path(os.environ["FAKE_MISE_ROOT"])
tools = json.loads(__TOOLS_JSON__)
args = sys.argv[1:]
record = {
    "args": args,
    "cwd": os.getcwd(),
    "xdg_config_home": os.environ.get("XDG_CONFIG_HOME"),
    "xdg_data_home": os.environ.get("XDG_DATA_HOME"),
    "xdg_cache_home": os.environ.get("XDG_CACHE_HOME"),
    "xdg_state_home": os.environ.get("XDG_STATE_HOME"),
    "mise_data_dir": os.environ.get("MISE_DATA_DIR"),
}
with open(root / "calls.jsonl", "a", encoding="utf-8") as handle:
    handle.write(json.dumps(record) + "\\n")
if "-C" in args:
    index = args.index("-C")
    command = args[index + 2] if len(args) > index + 2 else None
    rest = args[index + 3:]
else:
    command = args[0] if args else None
    rest = args[1:]
def maybe_fail(name, message_name=None):
    value = os.environ.get(name)
    if value:
        if message_name:
            message = os.environ.get(message_name)
            if message:
                print(message, file=sys.stderr)
        sys.exit(int(value))
if command == "config":
    maybe_fail("FAKE_MISE_CONFIG_EXIT")
    print(json.dumps([{"path": os.environ.get("FAKE_MISE_TARGET"), "tools": tools, "override": False}]))
    sys.exit(0)
if command == "ls":
    maybe_fail("FAKE_MISE_LS_EXIT")
    ls_file = root / "ls.json"
    sys.stdout.write(ls_file.read_text() if ls_file.exists() else "{}")
    sys.exit(0)
if command == "upgrade":
    maybe_fail("FAKE_MISE_UPGRADE_EXIT", "FAKE_MISE_UPGRADE_ERROR")
    print("mise fake upgrade")
    sys.exit(0)
if command == "install":
    maybe_fail("FAKE_MISE_INSTALL_EXIT", "FAKE_MISE_INSTALL_ERROR")
    print("mise fake install")
    sys.exit(0)
print(f"unexpected mise command: {args}", file=sys.stderr)
sys.exit(97)
"""


def configured_tools(config_path):
    return tuple(tomllib.loads(Path(config_path).read_text())["tools"].keys())


class FakeMiseFixture(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.repo = self.root / "repo"
        self.bin_dir = self.repo / "bin"
        self.bin_dir.mkdir(parents=True)
        for name in ("dotfiles-cli-install", "dotfiles-cli-update", "dotfiles-mise-lib.sh"):
            source = ROOT / "bin" / name
            destination = self.bin_dir / name
            shutil.copy2(source, destination)
            if name != "dotfiles-mise-lib.sh":
                destination.chmod(0o755)
        config_path = self.repo / ".config/mise/conf.d/00-dotfiles.toml"
        config_path.parent.mkdir(parents=True)
        shutil.copy2(CONFIG_SOURCE, config_path)
        self.configured_tools = configured_tools(config_path)
        self.install_script = self.bin_dir / "dotfiles-cli-install"
        self.update_script = self.bin_dir / "dotfiles-cli-update"
        self.home = self.root / "home"
        self.home.mkdir()
        self.xdg_config = self.root / "xdg config"
        self.xdg_data = self.root / "xdg data"
        self.xdg_cache = self.root / "xdg cache"
        self.xdg_state = self.root / "xdg state"
        self.target = self.xdg_config / "mise/conf.d/00-dotfiles.toml"
        self.target.parent.mkdir(parents=True)
        self.target.symlink_to(config_path)
        self.mise_data = self.xdg_data / "mise"
        self.install_root = self.mise_data / "installs"
        self.fake_root = self.root / "fake-state"
        self.fake_root.mkdir()
        self.fake_mise = self.root / "fake-mise"
        self.fake_mise.write_text(
            FAKE_MISE.replace("__PYTHON__", sys.executable).replace(
                "__TOOLS_JSON__", repr(json.dumps(list(self.configured_tools)))
            )
        )
        self.fake_mise.chmod(0o755)
        self.project = self.root / "project"
        self.project.mkdir()
        self.project.joinpath("mise.toml").write_text(
            '[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n'
        )
        self.project.joinpath("mise.lock").write_text("# project lock sentinel\n")
        self.project.joinpath("rust-toolchain.toml").write_text(
            "[toolchain]\nchannel = 'pinned-project'\n"
        )
        self.jq_dir = Path(shutil.which("jq")).parent
        self.bat_key = "aqua:sharkdp/bat"
        self.create_binary(self.bat_key, "bat")
        self.create_binary("aqua:BurntSushi/ripgrep", "rg")
        self.write_ls()

    def tearDown(self):
        self.temp.cleanup()

    def version_for(self, key):
        return BEHAVIOR_VERSIONS.get(key, DEFAULT_VERSION)

    @staticmethod
    def safe_key(key):
        return key.replace(":", "-").replace("/", "-")

    def install_path(self, key, version=None):
        return self.install_root / self.safe_key(key) / (version or self.version_for(key))

    def create_binary(self, key, command):
        path = self.install_path(key) / command
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"{command}\n")
        path.chmod(0o755)
        return path

    def snapshot_installs(self):
        if not self.install_root.exists():
            return {}
        return {
            str(path.relative_to(self.install_root)): (path.read_bytes(), path.stat().st_mtime_ns)
            for path in sorted(self.install_root.rglob("*"))
            if path.is_file()
        }

    def entry(self, key, installed=True, source=None, version=None):
        version = version or self.version_for(key)
        return {
            "version": version,
            "requested_version": "latest",
            "install_path": str(self.install_path(key, version)),
            "source": {
                "type": "mise.toml",
                "path": str(source or self.target),
            },
            "installed": installed,
            "active": installed,
        }

    def write_ls(self, entries=None):
        data = {}
        for key in self.configured_tools:
            data[key] = [self.entry(key)]
        if entries:
            data.update(entries)
        (self.fake_root / "ls.json").write_text(json.dumps(data))

    def env(self, **extra):
        env = {
            "HOME": str(self.home),
            "PATH": os.pathsep.join(
                [str(self.fake_root), str(self.jq_dir), "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
            ),
            "DOTFILES_MISE_BIN": str(self.fake_mise),
            "FAKE_MISE_ROOT": str(self.fake_root),
            "FAKE_MISE_TARGET": str(self.target),
            "FAKE_MISE_DATA_ROOT": str(self.mise_data),
            "XDG_CONFIG_HOME": str(self.xdg_config),
            "XDG_DATA_HOME": str(self.xdg_data),
            "XDG_CACHE_HOME": str(self.xdg_cache),
            "XDG_STATE_HOME": str(self.xdg_state),
        }
        env.update(extra)
        return env

    def run_script(self, script, *args, cwd=None, env=None):
        return subprocess.run(
            [str(script), *args],
            cwd=cwd or self.project,
            env=env or self.env(),
            capture_output=True,
            text=True,
            check=False,
        )

    def calls(self):
        log = self.fake_root / "calls.jsonl"
        if not log.exists():
            return []
        return [json.loads(line) for line in log.read_text().splitlines()]

    def command_calls(self, command):
        result = []
        for call in self.calls():
            args = call["args"]
            if "-C" in args:
                index = args.index("-C")
                if len(args) > index + 2 and args[index + 2] == command:
                    result.append(call)
        return result

    def command_names(self):
        names = []
        for call in self.calls():
            args = call["args"]
            self.assertNotIn("--force", args)
            if "-C" in args:
                index = args.index("-C")
                if len(args) > index + 2:
                    names.append(args[index + 2])
        return names

    def scratch_of(self, call):
        args = call["args"]
        index = args.index("-C")
        return args[index + 1]

    def assert_project_unchanged(self):
        self.assertEqual(
            self.project.joinpath("mise.toml").read_text(),
            '[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n',
        )
        self.assertEqual(
            self.project.joinpath("mise.lock").read_text(),
            "# project lock sentinel\n",
        )
        self.assertEqual(
            self.project.joinpath("rust-toolchain.toml").read_text(),
            "[toolchain]\nchannel = 'pinned-project'\n",
        )


class CliUpdateTests(FakeMiseFixture):
    def test_dry_run_scopes_to_dotfiles_tools_and_ignores_project_and_other_global(self):
        other_source = self.xdg_config / "mise/config.toml"
        other_source.parent.mkdir(parents=True, exist_ok=True)
        other_source.write_text('[tools]\n"aqua:jqlang/jq" = "latest"\n')
        data = json.loads((self.fake_root / "ls.json").read_text())
        data["aqua:jqlang/jq"] = [
            {
                "version": "1.8.2",
                "requested_version": "latest",
                "install_path": str(self.install_root / "jq/1.8.2"),
                "source": {"type": "mise.toml", "path": str(other_source)},
                "installed": True,
                "active": True,
            }
        ]
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.update_script, "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        upgrade_calls = self.command_calls("upgrade")
        self.assertEqual(len(upgrade_calls), 1)
        args = upgrade_calls[0]["args"]
        self.assertIn("--global", args)
        self.assertIn("--dry-run", args)
        self.assertNotIn("--force", args)
        tool_args = {
            arg for arg in args if arg in self.configured_tools or arg == "aqua:jqlang/jq"
        }
        self.assertEqual(tool_args, set(self.configured_tools))
        scratch = Path(self.scratch_of(upgrade_calls[0]))
        self.assertNotEqual(scratch.resolve(), self.project.resolve())
        self.assertFalse(str(scratch).startswith(str(self.project)))
        self.assertEqual(upgrade_calls[0]["xdg_config_home"], str(self.xdg_config))
        self.assertEqual(upgrade_calls[0]["xdg_data_home"], str(self.xdg_data))
        self.assertEqual(upgrade_calls[0]["xdg_cache_home"], str(self.xdg_cache))
        self.assertEqual(upgrade_calls[0]["xdg_state_home"], str(self.xdg_state))
        self.assertEqual(self.command_names(), ["ls", "upgrade"])
        self.assert_project_unchanged()

    def test_real_update_omits_dry_run_and_propagates_status_and_stderr(self):
        result = self.run_script(
            self.update_script,
            env=self.env(
                FAKE_MISE_UPGRADE_EXIT="23",
                FAKE_MISE_UPGRADE_ERROR="upgrade failed in fake mise",
            ),
        )
        self.assertEqual(result.returncode, 23)
        self.assertIn("upgrade failed in fake mise", result.stderr)
        args = self.command_calls("upgrade")[0]["args"]
        self.assertNotIn("--dry-run", args)
        self.assertIn("--global", args)
        self.assertNotIn("--force", args)
        self.assertEqual({arg for arg in args if arg in self.configured_tools}, set(self.configured_tools))
        self.assertEqual(self.command_names(), ["ls", "upgrade"])

    def test_empty_managed_selection_never_runs_unrestricted_upgrade(self):
        other_source = self.xdg_config / "mise/config.toml"
        other_source.parent.mkdir(parents=True, exist_ok=True)
        data = {
            "aqua:jqlang/jq": [
                {
                    "version": "1.8.2",
                    "source": {"type": "mise.toml", "path": str(other_source)},
                    "installed": True,
                    "active": True,
                }
            ]
        }
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.update_script)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no dotfiles-managed tools found", result.stderr)
        self.assertEqual(self.command_calls("upgrade"), [])
        self.assertEqual(self.command_names(), ["ls"])

    def test_ls_failure_propagates_status(self):
        result = self.run_script(self.update_script, env=self.env(FAKE_MISE_LS_EXIT="17"))
        self.assertEqual(result.returncode, 17)
        self.assertEqual(self.command_calls("upgrade"), [])
        self.assertIn("could not read global Mise tool state", result.stderr)
        self.assertEqual(self.command_names(), ["ls"])

    def test_relative_xdg_config_falls_back_to_home_default(self):
        default_target = self.home / ".config/mise/conf.d/00-dotfiles.toml"
        default_target.parent.mkdir(parents=True)
        default_target.symlink_to(self.repo / ".config/mise/conf.d/00-dotfiles.toml")
        data = {}
        for key in self.configured_tools:
            data[key] = [self.entry(key, source=default_target)]
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(
            self.update_script,
            "--dry-run",
            env=self.env(XDG_CONFIG_HOME="relative/path"),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        upgrade = self.command_calls("upgrade")[0]
        self.assertEqual(upgrade["xdg_config_home"], str(self.home / ".config"))
        self.assertEqual({arg for arg in upgrade["args"] if arg in self.configured_tools}, set(self.configured_tools))

    def test_missing_linked_fragment_reports_error(self):
        self.target.unlink()
        result = self.run_script(self.update_script, "--dry-run")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Mise global config fragment is missing", result.stderr)
        self.assertEqual(self.command_calls("upgrade"), [])

    def test_invalid_explicit_mise_binary_reports_error(self):
        missing = str(self.root / "missing-mise")
        result = self.run_script(self.update_script, env=self.env(DOTFILES_MISE_BIN=missing))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("DOTFILES_MISE_BIN is not executable", result.stderr)
        self.assertIn(missing, result.stderr)
        self.assertEqual(self.calls(), [])

    def test_replaced_fragment_cannot_target_unrelated_tools_for_upgrade(self):
        foreign_fragment = self.root / "foreign-fragment.toml"
        foreign_fragment.write_text('[tools]\n"aqua:jqlang/jq" = "latest"\n')
        self.target.unlink()
        self.target.symlink_to(foreign_fragment)
        data = json.loads((self.fake_root / "ls.json").read_text())
        data["aqua:jqlang/jq"] = [
            {
                "version": "1.8.2",
                "requested_version": "latest",
                "install_path": str(self.install_root / "jq/1.8.2"),
                "source": {"type": "mise.toml", "path": str(self.target)},
                "installed": True,
                "active": True,
            }
        ]
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.update_script, "--dry-run")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not owned", result.stderr)
        self.assertEqual(self.command_calls("upgrade"), [])

    def test_regular_file_fragment_is_not_treated_as_owned(self):
        content = self.target.read_text()
        self.target.unlink()
        self.target.write_text(content)
        result = self.run_script(self.update_script, "--dry-run")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not owned", result.stderr)
        self.assertEqual(self.command_calls("upgrade"), [])

    def test_inactive_managed_tool_is_not_selected_for_upgrade(self):
        data = json.loads((self.fake_root / "ls.json").read_text())
        data[self.bat_key][0]["installed"] = True
        data[self.bat_key][0]["active"] = False
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.update_script, "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        args = self.command_calls("upgrade")[0]["args"]
        self.assertNotIn(self.bat_key, args)
        self.assertEqual(
            {arg for arg in args if arg in self.configured_tools},
            set(self.configured_tools) - {self.bat_key},
        )


class CliInstallTests(FakeMiseFixture):
    def test_install_global_scope_only_managed_tools(self):
        other_source = self.xdg_config / "mise/config.toml"
        other_source.parent.mkdir(parents=True, exist_ok=True)
        other_source.write_text('[tools]\n"aqua:jqlang/jq" = "latest"\n')
        data = json.loads((self.fake_root / "ls.json").read_text())
        data["aqua:jqlang/jq"] = [
            {
                "version": "1.8.2",
                "requested_version": "latest",
                "install_path": str(self.install_root / "jq/1.8.2"),
                "source": {"type": "mise.toml", "path": str(other_source)},
                "installed": False,
                "active": False,
            }
        ]
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.install_script)
        self.assertEqual(result.returncode, 0, result.stderr)
        install_calls = self.command_calls("install")
        self.assertEqual(len(install_calls), 1)
        install_args = install_calls[0]["args"]
        self.assertNotIn("--force", install_args)
        self.assertNotIn("aqua:jqlang/jq", install_args)
        index = install_args.index("install")
        self.assertEqual(set(install_args[index + 1 :]), set(self.configured_tools))
        scratch = Path(self.scratch_of(install_calls[0]))
        self.assertNotEqual(scratch.resolve(), self.project.resolve())
        self.assertEqual(self.command_names(), ["ls", "config", "install"])
        self.assert_project_unchanged()

    def test_successful_install_tolerates_unrelated_invalid_shim(self):
        before = self.snapshot_installs()
        shims = self.mise_data / "shims"
        shims.mkdir(parents=True)
        broken = shims / "unrelated-broken"
        broken.symlink_to("/nonexistent/unrelated-target")
        result = self.run_script(self.install_script)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(broken.is_symlink())
        self.assertEqual(os.readlink(broken), "/nonexistent/unrelated-target")
        self.assertEqual(self.command_names(), ["ls", "config", "install"])
        self.assertEqual(self.snapshot_installs(), before)

    def test_failed_install_preserves_original_status_without_retry_or_repair(self):
        cases = [
            ("42", "no native release asset for aqua:sharkdp/bat on arm64"),
            ("7", "network unreachable while downloading aqua:sharkdp/bat"),
        ]
        for exit_code, error_message in cases:
            with self.subTest(exit_code=exit_code):
                self.temp.cleanup()
                self.setUp()
                before = self.snapshot_installs()
                result = self.run_script(
                    self.install_script,
                    env=self.env(
                        FAKE_MISE_INSTALL_EXIT=exit_code,
                        FAKE_MISE_INSTALL_ERROR=error_message,
                    ),
                )
                self.assertEqual(result.returncode, int(exit_code))
                self.assertIn(error_message, result.stderr)
                self.assertIn("Mise failed to install dotfiles-managed CLI tools", result.stderr)
                self.assertIn("pin a known working version", result.stderr)
                self.assertNotIn("Existing working installations were left untouched", result.stderr)
                self.assertEqual(self.command_names(), ["ls", "config", "install"])
                self.assertEqual(self.snapshot_installs(), before)
                self.assert_project_unchanged()

    def test_ls_lookup_failure_preserves_working_binaries_without_install(self):
        before = self.snapshot_installs()
        result = self.run_script(self.install_script, env=self.env(FAKE_MISE_LS_EXIT="19"))
        self.assertEqual(result.returncode, 19)
        self.assertEqual(self.command_calls("install"), [])
        self.assertIn("could not read global Mise tool state", result.stderr)
        self.assertEqual(self.command_names(), ["ls"])
        self.assertEqual(self.snapshot_installs(), before)

    def test_conflicting_user_tool_definition_is_rejected_without_changes(self):
        user_config = self.xdg_config / "mise/config.toml"
        user_config.parent.mkdir(parents=True, exist_ok=True)
        user_config.write_text('[tools]\nbat = "0.24.0"\n')
        data = json.loads((self.fake_root / "ls.json").read_text())
        data["bat"] = [
            {
                "version": "0.24.0",
                "requested_version": "0.24.0",
                "install_path": str(self.install_root / "bat/0.24.0"),
                "source": {"type": "mise.toml", "path": str(user_config)},
                "installed": False,
                "active": False,
            }
        ]
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.install_script)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("conflicting existing global Mise tool definition bat", result.stderr)
        self.assertEqual(self.command_calls("install"), [])
        self.assertEqual(user_config.read_text(), '[tools]\nbat = "0.24.0"\n')
        self.assertEqual(self.target.stat().st_size > 0, True)
        self.assert_project_unchanged()

    def test_same_key_user_override_is_preserved_and_warned(self):
        user_config = self.xdg_config / "mise/config.toml"
        user_config.parent.mkdir(parents=True, exist_ok=True)
        user_config.write_text('[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n')
        data = json.loads((self.fake_root / "ls.json").read_text())
        data[self.bat_key] = [
            {
                "version": "0.25.0",
                "requested_version": "0.25.0",
                "install_path": str(self.install_path(self.bat_key, "0.25.0")),
                "source": {"type": "mise.toml", "path": str(user_config)},
                "installed": False,
                "active": False,
            }
        ]
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.install_script)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("takes precedence over the dotfiles fragment", result.stderr)
        install_args = self.command_calls("install")[0]["args"]
        self.assertNotIn(self.bat_key, install_args)
        self.assertEqual(
            {arg for arg in install_args if arg in self.configured_tools},
            set(self.configured_tools) - {self.bat_key},
        )
        self.assertEqual(user_config.read_text(), '[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n')

    def test_custom_mise_dirs_are_respected(self):
        custom_config = self.root / "custom config"
        custom_data = self.root / "custom data"
        target = custom_config / "conf.d/00-dotfiles.toml"
        target.parent.mkdir(parents=True)
        target.symlink_to(self.repo / ".config/mise/conf.d/00-dotfiles.toml")
        data = {}
        for key in self.configured_tools:
            entry = self.entry(key, source=target)
            install_path = custom_data / "installs" / self.safe_key(key) / self.version_for(key)
            entry["install_path"] = str(install_path)
            data[key] = [entry]
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        env = self.env(
            MISE_CONFIG_DIR=str(custom_config),
            MISE_DATA_DIR=str(custom_data),
            FAKE_MISE_TARGET=str(target),
            FAKE_MISE_DATA_ROOT=str(custom_data),
        )
        result = self.run_script(self.install_script, env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.command_calls("install")[0]["mise_data_dir"],
            str(custom_data),
        )
        self.assertFalse((self.mise_data / "shims").exists())
        result = self.run_script(self.update_script, "--dry-run", env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        upgrade = self.command_calls("upgrade")[-1]
        self.assertEqual(upgrade["mise_data_dir"], str(custom_data))
        self.assertEqual({arg for arg in upgrade["args"] if arg in self.configured_tools}, set(self.configured_tools))

    def test_mise_on_path_is_resolved_when_explicit_binary_is_unset(self):
        path_bin = self.root / "path-bin"
        path_bin.mkdir()
        (path_bin / "mise").symlink_to(self.fake_mise)
        env = self.env()
        env.pop("DOTFILES_MISE_BIN")
        env["PATH"] = os.pathsep.join([str(path_bin), env["PATH"]])
        result = self.run_script(self.install_script, env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        install_args = self.command_calls("install")[0]["args"]
        index = install_args.index("install")
        self.assertEqual(set(install_args[index + 1 :]), set(self.configured_tools))

    def test_invalid_explicit_mise_binary_reports_error(self):
        missing = str(self.root / "missing-mise")
        result = self.run_script(self.install_script, env=self.env(DOTFILES_MISE_BIN=missing))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("DOTFILES_MISE_BIN is not executable", result.stderr)
        self.assertIn(missing, result.stderr)
        self.assertEqual(self.calls(), [])

    def test_replaced_fragment_blocks_install_before_treating_tools_as_managed(self):
        foreign_fragment = self.root / "foreign-fragment.toml"
        foreign_fragment.write_text('[tools]\n"aqua:jqlang/jq" = "latest"\n')
        self.target.unlink()
        self.target.symlink_to(foreign_fragment)
        result = self.run_script(self.install_script)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not owned", result.stderr)
        self.assertEqual(self.command_calls("install"), [])


class MiseSelectionTests(unittest.TestCase):
    def lib_output(self, function, payload, args=("/owned", "/tracked", "/other")):
        library = ROOT / "bin/dotfiles-mise-lib.sh"
        command = (
            f"source {shlex.quote(str(library))}; "
            f"printf '%s' \"$TEST_JSON\" | {function} "
            + " ".join(shlex.quote(arg) for arg in args)
        )
        env = os.environ.copy()
        env["TEST_JSON"] = json.dumps(payload)
        result = subprocess.run(
            ["bash", "-c", command],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.splitlines()

    def test_managed_keys_selects_only_active_managed_entries(self):
        inactive = {
            "version": "0.25.0",
            "source": {"path": "/owned"},
            "installed": True,
            "active": False,
        }
        active = {
            "version": "0.27.0",
            "source": {"path": "/owned"},
            "installed": True,
            "active": True,
        }
        absent_active = {
            "version": "0.28.0",
            "source": {"path": "/owned"},
            "installed": True,
        }
        uninstalled = {
            "version": "0.29.0",
            "source": {"path": "/owned"},
            "installed": False,
            "active": True,
        }
        self.assertEqual(
            self.lib_output("dotfiles_mise_managed_keys", {"aqua:sharkdp/bat": [inactive]}),
            [],
        )
        self.assertEqual(
            self.lib_output("dotfiles_mise_managed_keys", {"aqua:sharkdp/bat": [inactive, active]}),
            ["aqua:sharkdp/bat"],
        )
        self.assertEqual(
            self.lib_output("dotfiles_mise_managed_keys", {"aqua:sharkdp/bat": [uninstalled, absent_active]}),
            ["aqua:sharkdp/bat"],
        )
        self.assertEqual(
            self.lib_output(
                "dotfiles_mise_managed_keys",
                {
                    "aqua:sharkdp/bat": [inactive],
                    "unrelated": [{"version": "1", "source": {"path": "/foreign"}, "installed": True, "active": True}],
                },
            ),
            [],
        )


class MigrationPolicyTests(unittest.TestCase):
    def test_tracked_mise_config_uses_aqua_latest_and_expected_settings(self):
        config = tomllib.loads(CONFIG_SOURCE.read_text())
        tools = config["tools"]
        settings = config["settings"]
        self.assertTrue(tools)
        self.assertTrue(all(key.startswith("aqua:") for key in tools))
        self.assertTrue(all(value == "latest" for value in tools.values()))
        self.assertIn(self.behavior_bat_key(), tools)
        self.assertIn(self.behavior_ripgrep_key(), tools)
        self.assertEqual(settings.get("jobs"), 8)
        self.assertEqual(settings.get("fetch_remote_versions_cache"), "1h")
        self.assertEqual(settings.get("minimum_release_age"), "24h")

    @staticmethod
    def behavior_bat_key():
        return "aqua:sharkdp/bat"

    @staticmethod
    def behavior_ripgrep_key():
        return "aqua:BurntSushi/ripgrep"

    def test_no_compilation_resolver_or_forced_reinstall_policy_remains(self):
        files = [
            ROOT / "new.bash",
            ROOT / "setup-config.sh",
            ROOT / "bin/dotfiles-cli-install",
            ROOT / "bin/dotfiles-cli-update",
            ROOT / "bin/dotfiles-mise-lib.sh",
            ROOT / "bin/dotfiles-rustup-update",
            ROOT / "bin/dotfiles-rust-update",
            CONFIG_SOURCE,
        ]
        content = "\n".join(path.read_text() for path in files)
        self.assertNotIn("cargo-binstall-latest", content)
        self.assertIsNone(re.search(r"--force(?!-bottle)", content))
        self.assertNotIn("--disable-strategies", content)
        self.assertNotIn("quickinstall", content.lower())
        self.assertNotIn("cargo:", CONFIG_SOURCE.read_text())
        self.assertFalse((ROOT / "bin/cargo-binstall-latest").exists())
        self.assertFalse((ROOT / "tests/test_cargo_binstall_latest.py").exists())


if __name__ == "__main__":
    unittest.main()
