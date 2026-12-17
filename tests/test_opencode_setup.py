import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASH = shutil.which("bash")
SETUP = ROOT / "bin" / "dotfiles-opencode-setup"
SKILLS = [
    "chrome-devtools",
    "chrome-devtools-cli",
    "a11y-debugging",
    "cookie-debugging",
    "debug-optimize-lcp",
    "inspect-in-devtools",
    "memory-leak-debugging",
    "troubleshooting",
]


class OpenCodeSetupTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir()
        self.config = self.root / "config"
        self.state = self.root / "state"
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.package_root = self.root / "npm-global"
        self.package = self.package_root / "chrome-devtools-mcp"
        self.skills_source = self.package / "skills"
        self.call_log = self.root / "calls.log"
        self.install_log = self.root / "install.log"
        self.mcp_state = self.root / "mcp-state"
        self._write_package_skills()
        self._write_shims()
        self.env = {
            "HOME": str(self.home),
            "PATH": os.pathsep.join(
                [str(self.bin), str(self.home / ".local/bin"), "/usr/bin", "/bin"]
            ),
            "XDG_CONFIG_HOME": str(self.config),
            "XDG_STATE_HOME": str(self.state),
            "CALL_LOG": str(self.call_log),
            "INSTALL_LOG": str(self.install_log),
            "NPM_GLOBAL_ROOT": str(self.package_root),
            "OPENCODE_MCP_STATE": str(self.mcp_state),
        }

    def tearDown(self):
        self.temp.cleanup()

    def _write_package_skills(self):
        for name in SKILLS:
            directory = self.skills_source / name
            directory.mkdir(parents=True)
            (directory / "SKILL.md").write_text(
                f"---\nname: {name}\n---\n{name} instructions\n"
            )

    def _write_shims(self):
        npm = self.bin / "npm"
        npm.write_text(
            "#!/bin/sh\n"
            'printf "npm %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$1" in\n'
            'root) printf "%s\\n" "$NPM_GLOBAL_ROOT" ;;\n'
            'install)\n'
            '  if [ "${NPM_INSTALL_FAIL:-0}" = 1 ]; then exit 1; fi\n'
            '  mkdir -p "$HOME/.local/bin"\n'
            '  printf "#!/bin/sh\\nexit 0\\n" > "$HOME/.local/bin/chrome-devtools"\n'
            '  chmod 755 "$HOME/.local/bin/chrome-devtools"\n'
            '  cp "$HOME/.local/bin/chrome-devtools" "$HOME/.local/bin/chrome-devtools-mcp"\n'
            '  printf "installed\\n" >> "$INSTALL_LOG"\n'
            '  ;;\n'
            'esac\n'
            "exit 0\n"
        )
        npm.chmod(0o755)
        opencode = self.bin / "opencode"
        opencode.write_text(
            "#!/bin/sh\n"
            'printf "opencode %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$1" in\n'
            "mcp)\n"
            '  case "$2" in\n'
            '    list) if [ -f "$OPENCODE_MCP_STATE" ]; then printf "chrome-devtools connected\\n"; else printf "No MCP servers configured\\n"; fi ;;\n'
            '    add)\n'
            '      if [ "${OPENCODE_ADD_FAIL:-0}" = 1 ]; then exit 1; fi\n'
            '      printf "chrome-devtools\\n" > "$OPENCODE_MCP_STATE"\n'
            "      ;;\n"
            "  esac\n"
            "  ;;\n"
            "debug)\n"
            '  if [ "$2" = config ]; then\n'
            '    if [ -f "$OPENCODE_MCP_STATE" ]; then printf \'[{"type":"document","info":{"mcp":{"servers":{"chrome-devtools":{"type":"local"}}}}}]\'; else printf "[]"; fi\n'
            "    printf \"\\n\"\n"
            "  fi\n"
            "  ;;\n"
            "esac\n"
            "exit 0\n"
        )
        opencode.chmod(0o755)

    def run_setup(self, check=True, extra_env=None):
        env = self.env.copy()
        if extra_env:
            env.update(extra_env)
        result = subprocess.run(
            [BASH, str(SETUP)],
            env=env,
            text=True,
            capture_output=True,
            timeout=30,
            check=False,
        )
        if check and result.returncode != 0:
            self.fail(result.stdout + result.stderr)
        return result

    def installed_skill(self, name):
        return self.config / "opencode/skills" / name / "SKILL.md"

    def test_first_run_installs_cli_skills_and_registers_mcp_once(self):
        first = self.run_setup()
        self.assertIn("Chrome browser access uses a dedicated persistent agent Chrome profile per repository", first.stdout)
        self.assertIn("Installed skill: chrome-devtools", first.stdout)
        self.assertEqual(self.install_log.read_text(), "installed\n")
        calls = self.call_log.read_text()
        self.assertIn("npm install --global chrome-devtools-mcp@latest", calls)
        self.assertIn(
            f"opencode mcp add chrome-devtools --global -- {ROOT / 'bin' / 'ai-chrome'} mcp",
            calls,
        )
        self.assertNotIn("--autoConnect", calls)
        self.assertTrue(self.mcp_state.is_file())
        for name in SKILLS:
            self.assertEqual(
                self.installed_skill(name).read_text(),
                (self.skills_source / name / "SKILL.md").read_text(),
            )

        second = self.run_setup()
        self.assertIn("Chrome DevTools MCP server is already registered.", second.stdout)
        self.assertEqual(self.install_log.read_text(), "installed\n")
        calls = self.call_log.read_text()
        self.assertEqual(calls.count("npm install --global"), 1)
        self.assertEqual(calls.count("opencode mcp add "), 1)

    def _write_codex(self):
        codex = self.bin / "codex"
        codex.write_text(
            "#!/bin/sh\n"
            'printf "codex %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$2" in\n'
            '  get) test -f "$HOME/codex-entry" ;;\n'
            '  list) printf "[]"; exit "${LIST_STATUS:-0}" ;;\n'
            '  add) printf "%s" "$*" > "$HOME/codex-entry" ;;\n'
            "esac\n"
        )
        codex.chmod(0o755)

    def test_registers_codex_once_and_preserves_existing_entry(self):
        self._write_codex()
        self.run_setup()
        entry = self.home / "codex-entry"
        self.assertEqual(entry.read_text(), f"mcp add chrome-devtools -- {ROOT / 'bin/ai-chrome'} mcp")
        entry.write_text("custom configuration")
        self.run_setup()
        self.assertEqual(entry.read_text(), "custom configuration")
        self.assertEqual(self.call_log.read_text().count("codex mcp add "), 1)

    def test_codex_configuration_error_does_not_trigger_registration(self):
        self._write_codex()
        result = self.run_setup(check=False, extra_env={"LIST_STATUS": "1"})
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("codex mcp add ", self.call_log.read_text())

    def test_missing_server_is_repaired_even_when_cli_exists(self):
        self.run_setup()
        server = self.home / ".local/bin/chrome-devtools-mcp"
        server.unlink()
        self.run_setup(extra_env={"AI_CHROME_MCP_VERSION": "1.16.0"})
        self.assertTrue(server.is_file())
        self.assertIn("npm install --global chrome-devtools-mcp@1.16.0", self.call_log.read_text())

    def test_changed_official_skill_is_backed_up_and_unrelated_skills_survive(self):
        self.run_setup()
        changed = self.installed_skill("chrome-devtools")
        changed.write_text("local edit\n")
        unrelated = self.config / "opencode/skills/private-skill/SKILL.md"
        unrelated.parent.mkdir(parents=True)
        unrelated.write_text("keep me\n")

        self.run_setup()

        self.assertEqual(
            changed.read_text(),
            (self.skills_source / "chrome-devtools/SKILL.md").read_text(),
        )
        backups = list((self.state / "dotfiles").glob("opencode-skills-*/chrome-devtools/SKILL.md"))
        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0].read_text(), "local edit\n")
        self.assertEqual(stat.S_IMODE(backups[0].parents[1].stat().st_mode), 0o700)
        self.assertEqual(unrelated.read_text(), "keep me\n")

    def test_existing_mcp_entry_is_not_duplicated(self):
        self.mcp_state.write_text("chrome-devtools\n")
        result = self.run_setup()
        self.assertIn("Chrome DevTools MCP server is already registered.", result.stdout)
        self.assertNotIn("opencode mcp add ", self.call_log.read_text())
        self.assertTrue(self.installed_skill("chrome-devtools").is_file())

    def test_install_or_registration_failure_stops_setup(self):
        failed_install = self.run_setup(
            check=False,
            extra_env={"NPM_INSTALL_FAIL": "1"},
        )
        self.assertNotEqual(failed_install.returncode, 0)
        self.assertIn("failed to install chrome-devtools-mcp", failed_install.stderr)
        self.assertFalse((self.config / "opencode/skills/chrome-devtools").exists())

        shutil.rmtree(self.home / ".local/bin", ignore_errors=True)
        (self.home / ".local/bin").mkdir(parents=True, exist_ok=True)
        (self.home / ".local/bin/chrome-devtools").write_text("#!/bin/sh\nexit 0\n")
        (self.home / ".local/bin/chrome-devtools").chmod(0o755)
        failed_registration = self.run_setup(
            check=False,
            extra_env={"OPENCODE_ADD_FAIL": "1"},
        )
        self.assertNotEqual(failed_registration.returncode, 0)
        self.assertIn("failed to register the chrome-devtools MCP server", failed_registration.stderr)


if __name__ == "__main__":
    unittest.main()
