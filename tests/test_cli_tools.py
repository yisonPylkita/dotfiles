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
TOOLS = {
    "aqua:starship/starship": ("1.28.1", "starship"),
    "aqua:BurntSushi/ripgrep": ("16.0.0", "rg"),
    "aqua:lsd-rs/lsd": ("1.2.0", "lsd"),
    "aqua:sharkdp/bat": ("0.27.0", "bat"),
    "aqua:gitui-org/gitui": ("0.28.1", "gitui"),
    "aqua:zellij-org/zellij": ("0.46.2", "zellij"),
}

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
if args == ["--version"]:
    print(os.environ.get("FAKE_MISE_VERSION", "2026.12.16 test"))
    sys.exit(0)
if args[:2] == ["upgrade", "--help"]:
    print("--global --dry-run")
    sys.exit(0)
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
def data_root():
    return pathlib.Path(os.environ.get("MISE_DATA_DIR") or os.environ["FAKE_MISE_DATA_ROOT"])
def safe_key(key):
    return key.replace(":", "-").replace("/", "-")
def binary_path(key, version):
    return data_root() / "installs" / safe_key(key) / version / tools[key]
if command == "config":
    maybe_fail("FAKE_MISE_CONFIG_EXIT")
    print(json.dumps([{"path": os.environ.get("FAKE_MISE_TARGET"), "tools": list(tools.keys()), "override": False}]))
    sys.exit(0)
if command == "ls":
    maybe_fail("FAKE_MISE_LS_EXIT")
    ls_file = root / "ls.json"
    sys.stdout.write(ls_file.read_text() if ls_file.exists() else "{}")
    sys.exit(0)
if command == "upgrade":
    maybe_fail("FAKE_MISE_UPGRADE_EXIT")
    print("mise fake upgrade")
    sys.exit(0)
if command == "install":
    maybe_fail("FAKE_MISE_INSTALL_EXIT", "FAKE_MISE_INSTALL_ERROR")
    print("mise fake install")
    sys.exit(0)
if command == "reshim":
    maybe_fail("FAKE_MISE_RESHIM_EXIT")
    data = json.loads((root / "ls.json").read_text())
    shims = data_root() / "shims"
    shims.mkdir(parents=True, exist_ok=True)
    real_mise = pathlib.Path(__file__).resolve()
    broken = os.environ.get("FAKE_MISE_RESHIM_BROKEN") == "1"
    for key, entries in data.items():
        if key not in tools:
            continue
        for entry in entries:
            if not entry.get("installed", False):
                continue
            version = entry.get("version") or ""
            install_path = pathlib.Path(entry.get("install_path") or binary_path(key, version).parent)
            target = install_path / tools[key]
            if not (target.exists() and os.access(target, os.X_OK)):
                continue
            shim = shims / tools[key]
            if shim.exists() or shim.is_symlink():
                shim.unlink()
            shim.symlink_to(pathlib.Path(sys.executable) if broken else real_mise)
    print("mise fake reshim")
    sys.exit(0)
sys.exit(0)
"""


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
                "__TOOLS_JSON__", repr(json.dumps({key: TOOLS[key][1] for key in TOOLS}))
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
        self.write_ls()

    def tearDown(self):
        self.temp.cleanup()

    def install_path(self, key, version):
        safe = key.replace(":", "-").replace("/", "-")
        return self.install_root / safe / version

    def create_binary(self, key):
        version, binary_name = TOOLS[key]
        path = self.install_path(key, version) / binary_name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"{binary_name} {version}\n")
        path.chmod(0o755)
        return path

    def create_all_binaries(self, except_keys=()):
        for key in TOOLS:
            if key in except_keys:
                continue
            self.create_binary(key)

    def binary_snapshot(self):
        snapshot = {}
        for key in TOOLS:
            path = self.install_path(key, TOOLS[key][0]) / TOOLS[key][1]
            if path.exists():
                snapshot[key] = (path.read_bytes(), path.stat().st_mtime_ns)
        return snapshot

    def assert_no_repair_or_lookup_calls(self):
        commands = []
        for call in self.calls():
            args = call["args"]
            self.assertNotIn("--force", args)
            if "-C" in args:
                index = args.index("-C")
                if len(args) > index + 2:
                    commands.append(args[index + 2])
        self.assertNotIn("registry", commands)
        self.assertNotIn("which", commands)
        self.assertNotIn("uninstall", commands)
        self.assertEqual(list(self.install_root.rglob(".dotfiles-repair-*")) if self.install_root.exists() else [], [])

    def entry(self, key, installed=True, source=None, version=None):
        version = version or TOOLS[key][0]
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
        for key in TOOLS:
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
        tool_args = [arg for arg in args if arg in TOOLS or arg == "aqua:jqlang/jq"]
        self.assertEqual(set(tool_args), set(TOOLS))
        scratch = Path(self.scratch_of(upgrade_calls[0]))
        self.assertNotEqual(scratch.resolve(), self.project.resolve())
        self.assertFalse(str(scratch).startswith(str(self.project)))
        self.assertEqual(upgrade_calls[0]["xdg_config_home"], str(self.xdg_config))
        self.assertEqual(upgrade_calls[0]["xdg_data_home"], str(self.xdg_data))
        self.assertEqual(upgrade_calls[0]["xdg_cache_home"], str(self.xdg_cache))
        self.assertEqual(upgrade_calls[0]["xdg_state_home"], str(self.xdg_state))
        self.assert_project_unchanged()

    def test_real_update_omits_dry_run_and_propagates_status(self):
        result = self.run_script(
            self.update_script,
            env=self.env(FAKE_MISE_UPGRADE_EXIT="23"),
        )
        self.assertEqual(result.returncode, 23)
        args = self.command_calls("upgrade")[0]["args"]
        self.assertNotIn("--dry-run", args)
        self.assertIn("--global", args)
        self.assertNotIn("--force", args)
        self.assertEqual({arg for arg in args if arg in TOOLS}, set(TOOLS))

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

    def test_ls_failure_propagates_status(self):
        result = self.run_script(self.update_script, env=self.env(FAKE_MISE_LS_EXIT="17"))
        self.assertEqual(result.returncode, 17)
        self.assertEqual(self.command_calls("upgrade"), [])
        self.assertIn("could not read global Mise tool state", result.stderr)

    def test_rejects_too_old_mise(self):
        result = self.run_script(
            self.update_script,
            env=self.env(FAKE_MISE_VERSION="2025.1.0"),
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("incompatible mise", result.stderr)
        self.assertEqual(self.command_calls("ls"), [])
        self.assertEqual(self.command_calls("upgrade"), [])

    def test_relative_xdg_config_falls_back_to_home_default(self):
        default_target = self.home / ".config/mise/conf.d/00-dotfiles.toml"
        default_target.parent.mkdir(parents=True)
        default_target.symlink_to(self.repo / ".config/mise/conf.d/00-dotfiles.toml")
        data = {}
        for key in TOOLS:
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
        self.assertEqual({arg for arg in upgrade["args"] if arg in TOOLS}, set(TOOLS))

    def test_missing_linked_fragment_reports_error(self):
        self.target.unlink()
        result = self.run_script(self.update_script, "--dry-run")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Mise global config fragment is missing", result.stderr)
        self.assertEqual(self.command_calls("upgrade"), [])

    def test_missing_mise_reports_error(self):
        env = self.env(DOTFILES_MISE_BIN=str(self.root / "missing-mise"))
        result = self.run_script(self.update_script, env=env)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("mise is not installed", result.stderr)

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
        self.create_all_binaries()
        data = json.loads((self.fake_root / "ls.json").read_text())
        data["aqua:sharkdp/bat"][0]["installed"] = True
        data["aqua:sharkdp/bat"][0]["active"] = False
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.update_script, "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        args = self.command_calls("upgrade")[0]["args"]
        self.assertNotIn("aqua:sharkdp/bat", args)
        self.assertEqual({arg for arg in args if arg in TOOLS}, set(TOOLS) - {"aqua:sharkdp/bat"})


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
        self.create_all_binaries()
        result = self.run_script(self.install_script)
        self.assertEqual(result.returncode, 0, result.stderr)
        install_calls = self.command_calls("install")
        self.assertEqual(len(install_calls), 1)
        install_args = install_calls[0]["args"]
        self.assertNotIn("--force", install_args)
        self.assertNotIn("aqua:jqlang/jq", install_args)
        index = install_args.index("install")
        self.assertEqual(set(install_args[index + 1 :]), set(TOOLS))
        scratch = Path(self.scratch_of(install_calls[0]))
        self.assertNotEqual(scratch.resolve(), self.project.resolve())
        self.assertEqual(len(self.command_calls("reshim")), 1)
        self.assert_no_repair_or_lookup_calls()
        self.assert_project_unchanged()

    def test_install_creates_rg_shim_without_runtime_command_lookup(self):
        self.create_all_binaries()
        result = self.run_script(self.install_script)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.mise_data / "shims/rg").is_symlink())
        self.assertFalse((self.mise_data / "shims/ripgrep").exists())
        self.assert_no_repair_or_lookup_calls()
        self.assertEqual(self.command_calls("which"), [])
        self.assertEqual(self.command_calls("registry"), [])

    def test_failed_install_preserves_working_binaries_without_repair_or_retry(self):
        cases = [
            ("42", "no native release asset for aqua:sharkdp/bat on arm64"),
            ("7", "network unreachable while downloading aqua:sharkdp/bat"),
        ]
        for exit_code, error_message in cases:
            with self.subTest(exit_code=exit_code):
                self.temp.cleanup()
                self.setUp()
                self.create_all_binaries(except_keys=("aqua:sharkdp/bat",))
                before = self.binary_snapshot()
                data = json.loads((self.fake_root / "ls.json").read_text())
                data["aqua:sharkdp/bat"] = [
                    self.entry("aqua:sharkdp/bat", installed=False)
                ]
                (self.fake_root / "ls.json").write_text(json.dumps(data))
                result = self.run_script(
                    self.install_script,
                    env=self.env(
                        FAKE_MISE_INSTALL_EXIT=exit_code,
                        FAKE_MISE_INSTALL_ERROR=error_message,
                    ),
                )
                self.assertEqual(result.returncode, int(exit_code))
                self.assertIn(error_message, result.stderr)
                self.assertIn("Existing working installations were left untouched", result.stderr)
                self.assertIn("aqua:sharkdp/bat", result.stderr)
                self.assertIn("pin a known working version", result.stderr)
                self.assertEqual(len(self.command_calls("install")), 1)
                self.assertEqual(self.command_calls("reshim"), [])
                self.assert_no_repair_or_lookup_calls()
                self.assertEqual(self.binary_snapshot(), before)
                self.assert_project_unchanged()

    def test_ls_lookup_failure_preserves_working_binaries_without_install(self):
        self.create_all_binaries()
        before = self.binary_snapshot()
        result = self.run_script(self.install_script, env=self.env(FAKE_MISE_LS_EXIT="19"))
        self.assertEqual(result.returncode, 19)
        self.assertEqual(self.command_calls("install"), [])
        self.assertEqual(self.command_calls("reshim"), [])
        self.assertIn("could not read global Mise tool state", result.stderr)
        self.assert_no_repair_or_lookup_calls()
        self.assertEqual(self.binary_snapshot(), before)

    def test_conflicting_user_tool_definition_is_rejected_without_changes(self):
        user_config = self.xdg_config / "mise/config.toml"
        user_config.parent.mkdir(parents=True, exist_ok=True)
        user_config.write_text('[tools]\nbat = "0.24.0"\n')
        self.create_all_binaries()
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
        self.create_all_binaries(except_keys=("aqua:sharkdp/bat",))
        data = json.loads((self.fake_root / "ls.json").read_text())
        data["aqua:sharkdp/bat"] = [
            {
                "version": "0.25.0",
                "requested_version": "0.25.0",
                "install_path": str(self.install_path("aqua:sharkdp/bat", "0.25.0")),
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
        self.assertNotIn("aqua:sharkdp/bat", install_args)
        self.assertEqual(
            {arg for arg in install_args if arg in TOOLS},
            set(TOOLS) - {"aqua:sharkdp/bat"},
        )
        self.assertEqual(user_config.read_text(), '[tools]\n"aqua:sharkdp/bat" = "0.25.0"\n')

    def test_install_success_with_missing_active_tool_fails_safely(self):
        self.create_all_binaries()
        before = self.binary_snapshot()
        data = json.loads((self.fake_root / "ls.json").read_text())
        data["aqua:zellij-org/zellij"][0]["installed"] = False
        data["aqua:zellij-org/zellij"][0]["active"] = False
        (self.fake_root / "ls.json").write_text(json.dumps(data))
        result = self.run_script(self.install_script)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("required dotfiles-managed tools are not active after install", result.stderr)
        self.assertIn("aqua:zellij-org/zellij", result.stderr)
        self.assertIn("Existing working installations were left untouched", result.stderr)
        self.assertEqual(len(self.command_calls("install")), 1)
        self.assert_no_repair_or_lookup_calls()
        self.assertEqual(self.binary_snapshot(), before)

    def test_reshim_failure_preserves_installations_and_suggests_manual_command(self):
        self.create_all_binaries()
        before = self.binary_snapshot()
        result = self.run_script(
            self.install_script,
            env=self.env(FAKE_MISE_RESHIM_EXIT="31"),
        )
        self.assertEqual(result.returncode, 31)
        self.assertIn("failed to rebuild Mise shims", result.stderr)
        self.assertIn("mise reshim", result.stderr)
        self.assertEqual(len(self.command_calls("install")), 1)
        self.assert_no_repair_or_lookup_calls()
        self.assertEqual(self.binary_snapshot(), before)

    def test_broken_shim_is_reported_without_reinstalling_or_replacing_tool(self):
        self.create_all_binaries()
        before = self.binary_snapshot()
        result = self.run_script(
            self.install_script,
            env=self.env(FAKE_MISE_RESHIM_BROKEN="1"),
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not point to the selected Mise executable", result.stderr)
        self.assertIn("mise reshim", result.stderr)
        self.assertEqual(len(self.command_calls("install")), 1)
        self.assert_no_repair_or_lookup_calls()
        self.assertEqual(self.binary_snapshot(), before)

    def test_missing_shim_is_recreated_by_normal_reshim_without_reinstalling_tool(self):
        self.create_all_binaries()
        first = self.run_script(self.install_script)
        self.assertEqual(first.returncode, 0, first.stderr)
        before = self.binary_snapshot()
        shim = self.mise_data / "shims/zellij"
        shim.unlink()
        (self.fake_root / "calls.jsonl").unlink()
        second = self.run_script(self.install_script)
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertTrue(shim.is_symlink())
        self.assertEqual(len(self.command_calls("install")), 1)
        self.assertEqual(len(self.command_calls("reshim")), 1)
        self.assert_no_repair_or_lookup_calls()
        self.assertEqual(self.binary_snapshot(), before)

    def test_custom_mise_dirs_are_respected(self):
        custom_config = self.root / "custom config"
        custom_data = self.root / "custom data"
        target = custom_config / "conf.d/00-dotfiles.toml"
        target.parent.mkdir(parents=True)
        target.symlink_to(self.repo / ".config/mise/conf.d/00-dotfiles.toml")
        data = {}
        for key in TOOLS:
            entry = self.entry(key, source=target)
            install_path = custom_data / "installs" / self.safe_key(key) / TOOLS[key][0]
            entry["install_path"] = str(install_path)
            binary = install_path / TOOLS[key][1]
            binary.parent.mkdir(parents=True, exist_ok=True)
            binary.write_text(f"{TOOLS[key][1]} custom\n")
            binary.chmod(0o755)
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
        self.assertTrue((custom_data / "shims/zellij").is_symlink())
        self.assertFalse((self.mise_data / "shims").exists())
        self.assertEqual(
            self.command_calls("install")[0]["mise_data_dir"],
            str(custom_data),
        )
        result = self.run_script(self.update_script, "--dry-run", env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        upgrade = self.command_calls("upgrade")[-1]
        self.assertEqual(upgrade["mise_data_dir"], str(custom_data))
        self.assertEqual({arg for arg in upgrade["args"] if arg in TOOLS}, set(TOOLS))

    @staticmethod
    def safe_key(key):
        return key.replace(":", "-").replace("/", "-")

    def test_missing_mise_reports_error(self):
        env = self.env(DOTFILES_MISE_BIN=str(self.root / "missing-mise"))
        result = self.run_script(self.install_script, env=env)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("mise is not installed", result.stderr)

    def test_replaced_fragment_blocks_install_before_treating_tools_as_managed(self):
        self.create_all_binaries()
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


class MigrationStaticTests(unittest.TestCase):
    def test_tracked_mise_config_has_exact_managed_declarations(self):
        config = tomllib.loads(CONFIG_SOURCE.read_text())
        self.assertEqual(
            config["tools"],
            {
                "aqua:starship/starship": "latest",
                "aqua:BurntSushi/ripgrep": "latest",
                "aqua:lsd-rs/lsd": "latest",
                "aqua:sharkdp/bat": "latest",
                "aqua:gitui-org/gitui": "latest",
                "aqua:zellij-org/zellij": "latest",
            },
        )
        self.assertEqual(
            config["settings"],
            {
                "jobs": 8,
                "fetch_remote_versions_cache": "1h",
                "minimum_release_age": "24h",
            },
        )

    def test_cli_helpers_share_minimal_mise_library_without_command_metadata(self):
        library = (ROOT / "bin/dotfiles-mise-lib.sh").read_text()
        install = (ROOT / "bin/dotfiles-cli-install").read_text()
        self.assertIn("config ls --json", library)
        self.assertIn("ls --global --json", install)
        for forbidden in (
            "registry --json",
            "which --tool",
            "dotfiles_mise_expected_commands_tsv",
            "dotfiles_command_for_tool",
            "repair_managed_tool",
            "validate_managed_command",
            "repair_restored_error",
            "repair_recovery_error",
            ".dotfiles-repair",
            "awk",
        ):
            self.assertNotIn(forbidden, library)
            self.assertNotIn(forbidden, install)
        for name in ("dotfiles-cli-install", "dotfiles-cli-update"):
            helper = (ROOT / "bin" / name).read_text()
            self.assertIn("dotfiles-mise-lib.sh", helper)
            self.assertIn("dotfiles_init_env", helper)
            self.assertIn("dotfiles_prepare_cli_environment", helper)
            self.assertNotIn("normalize_abs()", helper)
            self.assertNotIn("version_ge()", helper)
            self.assertNotIn("find_mise()", helper)

    def test_no_compilation_resolver_or_forced_reinstall_paths_remain(self):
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
