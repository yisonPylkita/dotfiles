import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASH = "/bin/bash"
BASE_FORMULAS = ["zsh", "tmux", "jq", "htop"]
FORMULAS = [
    "zsh",
    "tmux",
    "neovim",
    "jq",
    "fzf",
    "git-lfs",
    "htop",
    "python",
    "node",
    "fnm",
    "direnv",
    "uv",
    "opencode",
]
APT_PACKAGES = [
    "zsh",
    "tmux",
    "cmake",
    "neovim",
    "build-essential",
    "pkg-config",
    "openssl",
    "libssl-dev",
    "jq",
    "fzf",
    "curl",
    "git",
    "git-lfs",
    "htop",
    "ca-certificates",
    "unzip",
    "fontconfig",
    "python3",
    "python3-venv",
    "python3-pip",
    "pipx",
    "direnv",
    "nodejs",
    "npm",
]


class BootstrapTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.home = self.root / "home with spaces"
        self.home.mkdir()
        self.fixture = self.root / "checkout"
        self.fixture.mkdir()
        self._copy_fixture()
        self.sysbin = self.root / "sysbin"
        self.sysbin.mkdir()
        for name in (
            "sh", "bash", "cat", "grep", "sed", "awk", "sort", "uniq", "wc",
            "head", "tail", "ls", "rm", "cp", "mv", "mkdir", "rmdir", "chmod",
            "chown", "readlink", "stat", "date", "find", "dirname", "basename",
            "tr", "cut", "id", "uname", "vi", "vim", "nvim", "less", "stty",
            "tput", "locale", "ps", "mktemp", "touch", "ln", "env", "install",
            "sleep", "whoami", "hostname", "shasum", "sha256sum", "cmp", "diff",
            "xargs", "tee",
        ):
            source = shutil.which(name, path="/usr/bin:/bin:/usr/sbin:/sbin")
            if source:
                (self.sysbin / name).symlink_to(os.path.realpath(source))

    def tearDown(self):
        self.temp.cleanup()

    def _copy_fixture(self):
        files = [
            "new.bash",
            "setup-config.sh",
            ".zshrc",
            ".zshenv",
            ".zprofile",
            ".config/zellij/config.kdl",
            ".config/ghostty/config.ghostty",
            ".config/mise/conf.d/00-dotfiles.toml",
            "nvim/init.vim",
            "bin/dotfiles-cli-install",
            "bin/dotfiles-cli-update",
            "bin/dotfiles-rustup-update",
            "bin/dotfiles-rust-update",
            "bin/dotfiles-ai-build",
            "bin/zellij-fork",
            "bin/dotfiles-opencode-setup",
            "bin/ai-chrome",
            "bin/rustup-report",
            "ai/AGENTS.md",
            "ai/skills/system-audit/SKILL.md",
            ".config/cd4a/config.json",
            "opencode/commands/web-debug.md",
            "opencode/plugins/deepseek-pricing/index.ts",
            "opencode/plugins/deepseek-pricing/schedule.mjs",
            "opencode/plugins/deepseek-pricing/tui.tsx",
        ]
        for relative in files:
            source = ROOT / relative
            destination = self.fixture / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, destination)

        helper = self.fixture / "bin/dotfiles-cli-install"
        helper.write_text(
            "#!/bin/sh\n"
            'printf "cli-install\\n" >> "$CALL_LOG"\n'
            'printf "install\\n" >> "$RUST_CLI_LOG"\n'
            'exit "${DOTFILES_CLI_INSTALL_EXIT:-0}"\n'
        )
        helper.chmod(0o755)

    def _write_shim(self, directory, name, body):
        path = directory / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)
        return path

    def _environment(self, system):
        shim_dir = self.root / "shims"
        shim_dir.mkdir(exist_ok=True)
        cargo_bin = self.home / ".cargo/bin"
        cargo_bin.mkdir(parents=True, exist_ok=True)
        (cargo_bin / "env").write_text('export PATH="$HOME/.cargo/bin:$PATH"\n')
        call_log = self.root / "calls.log"
        rustup_log = self.root / "rustup.log"
        rust_cli_log = self.root / "rust-cli.log"
        hook_count = self.root / "hook-count"
        formula_state = self.root / "brew-formulas"
        cask_state = self.root / "brew-casks"
        apt_state = self.root / "apt-packages"
        apt_index = self.root / "apt-index"
        npm_state = self.root / "npm-global"
        rustup_default = self.root / "rustup-default"
        installed_bin = self.root / "installed-bin"
        brew_prefix = self.root / "brew-prefix"
        apt_keyring = self.root / "apt-keyrings/mise-archive-keyring.asc"
        apt_source = self.root / "apt-sources/mise.list"
        fake_mise = self.root / "fake-mise"
        installed_bin.mkdir(exist_ok=True)
        formula_state.touch()
        cask_state.touch()
        apt_state.touch()
        npm_state.touch()
        rustup_default.touch()
        fake_mise.write_text("#!/bin/sh\nexit 0\n")
        fake_mise.chmod(0o755)

        self._write_shim(
            shim_dir,
            "uname",
            'printf "%s\\n" "$TEST_OS"',
        )
        self._write_shim(
            shim_dir,
            "brew",
            'printf "brew %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$1" in\n'
            'shellenv) printf ":\\n" ;;\n'
            '--prefix)\n'
            '  if [ "$2" = "mise" ]; then printf "%s\\n" "$BREW_PREFIX_DIR"; else printf ":\\n"; fi\n'
            '  ;;\n'
            'list)\n'
            '  if [ "$2" = "--formula" ]; then state=$BREW_FORMULAS; package=$3; else state=$BREW_CASKS; package=$3; fi\n'
            '  if grep -Fqx "$package" "$state"; then exit 0; fi\n'
            '  exit 1\n'
            '  ;;\n'
            'install)\n'
            '  if [ "${FAIL_BREW_INSTALL:-0}" = 1 ]; then exit 43; fi\n'
            '  cask=false\n'
            '  shift\n'
            '  for arg in "$@"; do\n'
            '    case "$arg" in\n'
            '      --cask) cask=true ;;\n'
            '      -*) ;;\n'
            '      *)\n'
            '        if [ "${FAIL_BREW_PACKAGE:-}" = "$arg" ]; then exit 44; fi\n'
            '        if [ "$cask" = true ]; then printf "%s\\n" "$arg" >> "$BREW_CASKS"; else printf "%s\\n" "$arg" >> "$BREW_FORMULAS"; fi\n'
            '        if [ "$arg" = mise ]; then mkdir -p "$BREW_PREFIX_DIR/bin"; cp "$FAKE_MISE" "$BREW_PREFIX_DIR/bin/mise"; chmod 755 "$BREW_PREFIX_DIR/bin/mise"; fi\n'
            '        ;;\n'
            '    esac\n'
            '  done\n'
            '  ;;\n'
            'upgrade)\n'
            '  if [ "${FAIL_BREW_INSTALL:-0}" = 1 ]; then exit 43; fi\n'
            '  for arg in "$@"; do if [ "$arg" = mise ]; then mkdir -p "$BREW_PREFIX_DIR/bin"; cp "$FAKE_MISE" "$BREW_PREFIX_DIR/bin/mise"; chmod 755 "$BREW_PREFIX_DIR/bin/mise"; fi; done\n'
            '  ;;\n'
            '*) exit 0 ;;\n'
            'esac',
        )
        self._write_shim(
            shim_dir,
            "sudo",
            'printf "sudo %s\\n" "$*" >> "$CALL_LOG"\nexec "$@"',
        )
        self._write_shim(
            shim_dir,
            "apt-get",
            'printf "apt-get %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$1" in\n'
            'update) touch "$APT_INDEX_FILE" ;;\n'
            'install)\n'
            '  if [ "${FAIL_APT_INSTALL:-0}" = 1 ]; then exit 47; fi\n'
            '  shift\n'
            '  [ "$1" = "-y" ] && shift\n'
            '  for package do\n'
            '    printf "%s\\n" "$package" >> "$APT_PACKAGES"\n'
            '    if [ "$package" = mise ]; then mkdir -p "$INSTALLED_BIN"; cp "$FAKE_MISE" "$INSTALLED_BIN/mise"; chmod 755 "$INSTALLED_BIN/mise"; fi\n'
            '  done\n'
            '  ;;\n'
            '*) exit 0 ;;\n'
            'esac',
        )
        self._write_shim(
            shim_dir,
            "dpkg-query",
            'for package do last=$package; done\n'
            'if grep -Fqx "$last" "$APT_PACKAGES"; then printf "ii \\n"; exit 0; fi\n'
            'exit 1',
        )
        self._write_shim(
            shim_dir,
            "find",
            'if [ "$1" = "/var/lib/apt/lists" ]; then\n'
            '  if [ -f "$APT_INDEX_FILE" ]; then printf "/var/lib/apt/lists/mock\\n"; fi\n'
            '  exit 0\n'
            'fi\n'
            f'exec {shutil.which("find")} "$@"',
        )
        self._write_shim(
            shim_dir,
            "lsb_release",
            'case "$1" in -si) printf "Ubuntu\\n" ;; -sr) printf "26.04\\n" ;; esac',
        )
        self._write_shim(
            shim_dir,
            "getent",
            'printf "%s:x:1000:1000::%s:%s\\n" "$TEST_LOGIN_USER" "$HOME" "$ZSH_PATH"',
        )
        self._write_shim(
            shim_dir,
            "dscl",
            'printf "UserShell: %s\\n" "$ZSH_PATH"',
        )
        self._write_shim(
            shim_dir,
            "id",
            'if [ "$1" = "-un" ]; then printf "%s\\n" "$TEST_LOGIN_USER"; else exec /usr/bin/id "$@"; fi',
        )
        self._write_shim(
            shim_dir,
            "git",
            'printf "git %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$1" in\n'
            'config) if [ "$2" = "--global" ] && [ "$3" = "--get" ]; then exit 0; fi ;;\n'
            'lfs) exit 0 ;;\n'
            'clone)\n'
            '  for destination do target=$destination; done\n'
            '  mkdir -p "$target"\n'
            '  case "$target" in\n'
            '    */.fzf)\n'
            '      printf \'%s\\n\' \'#!/bin/sh\' \'printf "fzf-install\\n" >> "$CALL_LOG"\' > "$target/install"\n'
            '      chmod 755 "$target/install"\n'
            '      ;;\n'
            '  esac\n'
            '  ;;\n'
            'esac\nexit 0',
        )
        self._write_shim(
            shim_dir,
            "git-lfs",
            'printf "git-lfs %s\\n" "$*" >> "$CALL_LOG"\nexit 0',
        )
        self._write_shim(
            shim_dir,
            "curl",
            'printf "curl %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$*" in\n'
            '  *https://mise.jdx.dev/gpg-key.pub*)\n'
            '    out=""\n'
            '    prev=""\n'
            '    for arg in "$@"; do\n'
            '      if [ "$prev" = "-o" ]; then out=$arg; fi\n'
            '      prev=$arg\n'
            '    done\n'
            '    cp "$MISE_KEY_FIXTURE" "$out"\n'
            '    exit 0\n'
            '    ;;\n'
            'esac\n'
            'exit 91',
        )
        self._write_shim(
            shim_dir,
            "ssh",
            'printf "ssh %s\\n" "$*" >> "$CALL_LOG"\nexit 1',
        )
        self._write_shim(
            shim_dir,
            "ssh-keygen",
            'printf "ssh-keygen %s\\n" "$*" >> "$CALL_LOG"\nexit 92',
        )
        self._write_shim(
            shim_dir,
            "chsh",
            'printf "chsh %s\\n" "$*" >> "$CALL_LOG"\nexit 0',
        )
        self._write_shim(
            shim_dir,
            "fnm",
            'printf "fnm %s\\n" "$*" >> "$CALL_LOG"\nif [ "$1" = env ]; then printf ":\\n"; fi\nexit 0',
        )
        self._write_shim(
            shim_dir,
            "node",
            'printf "node %s\\n" "$*" >> "$CALL_LOG"\nexit 0',
        )
        self._write_shim(
            shim_dir,
            "npm",
            'printf "npm %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$1" in\n'
            'config) exit 0 ;;\n'
            'root) printf "%s\\n" "$NPM_GLOBAL_ROOT"; exit 0 ;;\n'
            'list)\n'
            '  global=false\n'
            '  package=""\n'
            '  for argument do [ "$argument" = "--global" ] && global=true; package=$argument; done\n'
            '  if [ "$global" = true ]; then grep -Fqx "$package" "$NPM_GLOBAL_STATE"; else [ -f package.json ] && [ -f node_modules/.setup-installed ]; fi\n'
            '  ;;\n'
            'install)\n'
            '  global=false\n'
            '  package=""\n'
            '  for argument do [ "$argument" = "--global" ] && global=true; package=$argument; done\n'
            '  if [ "${FAIL_NPM_PACKAGE:-}" = "$package" ]; then exit 45; fi\n'
            '  if [ "$global" = true ]; then\n'
            '    printf "%s\\n" "$package" >> "$NPM_GLOBAL_STATE"\n'
            '    case "$package" in\n'
            '      chrome-devtools-mcp@*)\n'
            '        mkdir -p "$NPM_GLOBAL_ROOT/chrome-devtools-mcp/skills" "$HOME/.local/bin"\n'
            '        for skill in chrome-devtools chrome-devtools-cli a11y-debugging cookie-debugging debug-optimize-lcp inspect-in-devtools memory-leak-debugging troubleshooting; do\n'
            '          mkdir -p "$NPM_GLOBAL_ROOT/chrome-devtools-mcp/skills/$skill"\n'
            '          printf -- "---\\nname: %s\\n---\\n" "$skill" > "$NPM_GLOBAL_ROOT/chrome-devtools-mcp/skills/$skill/SKILL.md"\n'
            '        done\n'
            '        printf "#!/bin/sh\\nexit 0\\n" > "$HOME/.local/bin/chrome-devtools"\n'
            '        chmod 755 "$HOME/.local/bin/chrome-devtools"\n'
            '        cp "$HOME/.local/bin/chrome-devtools" "$HOME/.local/bin/chrome-devtools-mcp"\n'
            '        ;;\n'
            '      @opencode/cli)\n'
            '        mkdir -p "$HOME/.local/bin"\n'
            '        printf "#!/bin/sh\\nexit 0\\n" > "$HOME/.local/bin/opencode"\n'
            '        chmod 755 "$HOME/.local/bin/opencode"\n'
            '        ;;\n'
            '    esac\n'
            '  else\n'
            '    [ -f package.json ] || exit 49; mkdir -p node_modules; touch node_modules/.setup-installed\n'
            '  fi\n'
            '  ;;\n'
            '*) exit 0 ;;\n'
            'esac',
        )
        self._write_shim(
            shim_dir,
            "opencode",
            'printf "opencode %s\\n" "$*" >> "$CALL_LOG"\n'
            'case "$1" in\n'
            'mcp)\n'
            '  case "$2" in\n'
            '    list) if [ -f "$OPENCODE_MCP_STATE" ]; then printf "chrome-devtools connected\\n"; else printf "No MCP servers configured\\n"; fi ;;\n'
            '    add) printf "chrome-devtools\\n" > "$OPENCODE_MCP_STATE" ;;\n'
            '  esac\n'
            '  ;;\n'
            'debug)\n'
            '  if [ "$2" = config ]; then\n'
            '    if [ -f "$OPENCODE_MCP_STATE" ]; then printf "[{\\"type\\":\\"document\\",\\"info\\":{\\"mcp\\":{\\"servers\\":{\\"chrome-devtools\\":{\\"type\\":\\"local\\"}}}}}]\\n"; else printf "[]\\n"; fi\n'
            '  fi\n'
            '  ;;\n'
            'esac\n'
            'exit 0',
        )
        self._write_shim(
            shim_dir,
            "pipx",
            'printf "pipx %s\\n" "$*" >> "$CALL_LOG"\nexit 0',
        )
        self._write_shim(
            shim_dir,
            "uv",
            'printf "uv %s\\n" "$*" >> "$CALL_LOG"\nexit 0',
        )
        self._write_shim(shim_dir, "zsh", "exit 0")

        rustup = cargo_bin / "rustup"
        rustup.write_text(
            "#!/bin/sh\n"
            'printf "%s|%s|%s|%s|%s|%s\\n" "$*" "$PWD" "$CARGO_HOME" "$RUSTUP_HOME" "$CARGO_INSTALL_ROOT" "${RUSTUP_TOOLCHAIN-unset}" >> "$RUSTUP_LOG"\n'
            'case "$1" in\n'
            'toolchain)\n'
            '  if [ "$2" = list ]; then\n'
            '    if [ -f "$RUSTUP_DEFAULT" ]; then printf "stable-aarch64-apple-darwin (default)\\n"; fi\n'
            '    exit 0\n'
            '  fi\n'
            '  if [ "$2" = install ]; then touch "$RUSTUP_INSTALLED"; fi\n'
            '  ;;\n'
            'default) touch "$RUSTUP_DEFAULT" ;;\n'
            '*) exit 0 ;;\n'
            'esac',
        )
        rustup.chmod(0o755)
        (self.root / "rustup-installed").unlink(missing_ok=True)
        rustup_default.unlink()

        env = {
            "HOME": str(self.home),
            "PATH": os.pathsep.join(
                [
                    str(shim_dir),
                    str(installed_bin),
                    str(brew_prefix / "bin"),
                    str(self.sysbin),
                ]
            ),
            "SHELL": "/bin/bash",
            "USER": "stale-user-value",
            "TEST_OS": system,
            "TEST_LOGIN_USER": "bootstrap-user",
            "ZSH_PATH": str(shim_dir / "zsh"),
            "CALL_LOG": str(call_log),
            "RUSTUP_LOG": str(rustup_log),
            "RUST_CLI_LOG": str(rust_cli_log),
            "HOOK_COUNT": str(hook_count),
            "BREW_FORMULAS": str(formula_state),
            "BREW_CASKS": str(cask_state),
            "APT_PACKAGES": str(apt_state),
            "APT_INDEX_FILE": str(apt_index),
            "NPM_GLOBAL_STATE": str(npm_state),
            "NPM_GLOBAL_ROOT": str(self.home / ".local/lib/node_modules"),
            "OPENCODE_MCP_STATE": str(self.root / "opencode-mcp-state"),
            "RUSTUP_DEFAULT": str(rustup_default),
            "RUSTUP_INSTALLED": str(self.root / "rustup-installed"),
            "RUSTUP_TOOLCHAIN": "project-toolchain",
            "CARGO_HOME": str(self.root / "project-cargo"),
            "RUSTUP_HOME": str(self.root / "project-rustup"),
            "CARGO_INSTALL_ROOT": str(self.root / "project-install"),
            "BREW_PREFIX_DIR": str(brew_prefix),
            "INSTALLED_BIN": str(installed_bin),
            "FAKE_MISE": str(fake_mise),
            "MISE_KEY_FIXTURE": str(ROOT / "tests/fixtures/mise-gpg-key.pub"),
            "DOTFILES_MISE_APT_KEYRING": str(apt_keyring),
            "DOTFILES_MISE_APT_SOURCE": str(apt_source),
        }
        return env

    def _run(self, env, *arguments, script=None):
        return subprocess.run(
            [BASH, "-x", str(script or self.fixture / "new.bash"), *arguments],
            cwd=self.root,
            env=env,
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )

    def _install_hook(self):
        local_dir = self.home / ".config/dotfiles"
        local_dir.mkdir(parents=True, exist_ok=True)
        hook = local_dir / "setup.local.bash"
        hook_contents = (
            'case "$-" in *x*) exit 80 ;; esac\n'
            'count=0\n'
            '[ ! -f "$HOOK_COUNT" ] || count=$(cat "$HOOK_COUNT")\n'
            'printf "%s\\n" "$((count + 1))" > "$HOOK_COUNT"\n'
        )
        hook.write_text(hook_contents)
        (self.home / ".zsh_local").write_text("private zsh setting\n")
        (self.home / ".zshenv_local").write_text("private env setting\n")
        return hook, hook_contents

    def _drift_zshrc(self):
        zshrc = self.home / ".zshrc"
        zshrc.unlink()
        zshrc.write_text("local drift\n")

    def test_macos_gui_first_run_and_repeat_reconcile_without_upgrades(self):
        env = self._environment("Darwin")
        formulas = [package for package in FORMULAS if package != "jq"]
        Path(env["BREW_FORMULAS"]).write_text("\n".join(formulas) + "\n")
        Path(env["BREW_CASKS"]).write_text("ghostty\nfont-caskaydia-cove-nerd-font\n")
        shutil.copytree(self.fixture, self.home / "dotfiles")
        download_dir = self.root / "download"
        download_dir.mkdir()
        download_script = download_dir / "new.bash"
        shutil.copy2(self.fixture / "new.bash", download_script)
        hook, hook_contents = self._install_hook()

        first = self._run(env, "--gui", script=download_script)
        self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
        self.assertEqual((self.home / ".zsh_local").read_text(), "private zsh setting\n")
        self.assertEqual(hook.read_text(), hook_contents)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "1\n")
        self.assertTrue((self.home / ".config/ghostty/config.ghostty").is_symlink())
        self.assertFalse((self.home / ".config/alacritty").exists())
        self.assertEqual(Path(env["RUST_CLI_LOG"]).read_text().splitlines(), ["install"])
        self.assertIn("toolchain list", Path(env["RUSTUP_LOG"]).read_text())
        self.assertIn("toolchain install stable", Path(env["RUSTUP_LOG"]).read_text())
        self.assertIn("default stable", Path(env["RUSTUP_LOG"]).read_text())
        self.assertEqual(
            Path(env["RUSTUP_LOG"]).read_text().splitlines()[0].split("|"),
            [
                "toolchain list",
                str(self.home),
                str(self.home / ".cargo"),
                str(self.home / ".rustup"),
                str(self.home / ".cargo"),
                "unset",
            ],
        )
        self.assertIn("brew install jq", Path(env["CALL_LOG"]).read_text())
        self.assertIn("brew install --force-bottle mise", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("brew install zsh", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("brew install --cask codex", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("brew install --cask ghostty", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("brew install --cask font-caskaydia-cove-nerd-font", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("cargo-binstall", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("cargo-binstall", Path(env["RUSTUP_LOG"]).read_text())

        self._drift_zshrc()
        second = self._run(env, "--gui", script=download_script)
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "2\n")
        self.assertTrue((self.home / ".zshrc").is_symlink())
        backups = list((self.home / ".local/state/dotfiles").glob("dotfiles-setup-*"))
        self.assertEqual(len(backups), 1)
        backed_up = backups[0] / "originals" / str(self.home.resolve()).lstrip("/") / ".zshrc"
        self.assertEqual(backed_up.read_text(), "local drift\n")
        self.assertEqual(Path(env["RUST_CLI_LOG"]).read_text().splitlines(), ["install", "install"])
        self.assertEqual(Path(env["RUSTUP_LOG"]).read_text().count("toolchain install stable"), 1)
        self.assertEqual(Path(env["CALL_LOG"]).read_text().count("brew install "), 2)
        self.assertNotIn("brew update", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("brew upgrade", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("apt-get upgrade", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("curl ", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("ssh ", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("ssh-keygen ", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("chsh ", Path(env["CALL_LOG"]).read_text())
        self.assertEqual(
            Path(env["NPM_GLOBAL_STATE"]).read_text().splitlines(),
            ["chrome-devtools-mcp@latest"],
        )
        self.assertTrue((self.home / ".config/opencode/AGENTS.md").is_symlink())
        self.assertTrue(
            (self.home / ".config/opencode/skills/chrome-devtools/SKILL.md").is_file()
        )
        self.assertTrue(Path(env["OPENCODE_MCP_STATE"]).is_file())

    def test_existing_mise_on_path_is_used_without_package_install(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text("\n".join(FORMULAS) + "\n")
        Path(env["BREW_CASKS"]).write_text("ghostty\nfont-caskaydia-cove-nerd-font\n")
        mise_on_path = Path(env["INSTALLED_BIN"]) / "mise"
        shutil.copy2(env["FAKE_MISE"], mise_on_path)
        mise_on_path.chmod(0o755)
        result = self._run(env, "--gui")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(f"Using Mise at {mise_on_path}", result.stdout)
        calls = Path(env["CALL_LOG"]).read_text()
        self.assertNotIn("brew install --force-bottle mise", calls)
        self.assertIn("cli-install", calls)

    def test_explicit_bootstrap_mise_binary_is_used_without_package_install(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text("\n".join(FORMULAS) + "\n")
        Path(env["BREW_CASKS"]).write_text("ghostty\nfont-caskaydia-cove-nerd-font\n")
        explicit_mise = self.root / "explicit-mise"
        shutil.copy2(env["FAKE_MISE"], explicit_mise)
        explicit_mise.chmod(0o755)
        env["DOTFILES_MISE_BIN"] = str(explicit_mise)
        result = self._run(env, "--gui")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(f"Using Mise at {explicit_mise}", result.stdout)
        calls = Path(env["CALL_LOG"]).read_text()
        self.assertNotIn("brew install --force-bottle mise", calls)
        self.assertNotIn("brew upgrade --force-bottle mise", calls)
        self.assertIn("cli-install", calls)

    def test_invalid_explicit_bootstrap_mise_binary_fails_clearly(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text("\n".join(FORMULAS) + "\n")
        Path(env["BREW_CASKS"]).write_text("ghostty\nfont-caskaydia-cove-nerd-font\n")
        invalid_mise = self.root / "missing-explicit-mise"
        env["DOTFILES_MISE_BIN"] = str(invalid_mise)
        result = self._run(env, "--gui")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("DOTFILES_MISE_BIN is not executable", result.stderr)
        self.assertIn(str(invalid_mise), result.stderr)
        calls = Path(env["CALL_LOG"]).read_text() if Path(env["CALL_LOG"]).exists() else ""
        self.assertNotIn("brew install --force-bottle mise", calls)
        self.assertNotIn("cli-install", calls)
        self.assertNotIn("All done", result.stdout)

    def test_macos_optional_opencode_install_failure_continues_and_reports_retry(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text(
            "\n".join(package for package in FORMULAS if package != "opencode") + "\n"
        )
        Path(env["BREW_CASKS"]).write_text("ghostty\nfont-caskaydia-cove-nerd-font\n")
        stub = self.root / "shims/opencode"
        original_stub = stub.read_bytes()
        stub.unlink()
        env["FAIL_BREW_PACKAGE"] = "opencode"
        self._install_hook()
        first = self._run(env, "--gui")
        self.assertEqual(first.returncode, 1, first.stdout + first.stderr)
        self.assertIn("Core setup completed, but optional steps failed:", first.stderr)
        self.assertIn("OpenCode CLI installation and browser tools setup", first.stderr)
        self.assertIn("Retry: brew install opencode && bash", first.stderr)
        self.assertNotIn("All done", first.stdout)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "1\n")
        calls = Path(env["CALL_LOG"]).read_text().splitlines()
        self.assertIn("brew install opencode", calls)
        self.assertLess(calls.index("cli-install"), calls.index("brew install opencode"))
        self.assertNotIn("chrome-devtools-mcp@latest", Path(env["NPM_GLOBAL_STATE"]).read_text())
        self.assertFalse(Path(env["OPENCODE_MCP_STATE"]).exists())

        stub.write_bytes(original_stub)
        stub.chmod(0o755)
        env.pop("FAIL_BREW_PACKAGE", None)
        second = self._run(env, "--gui")
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "2\n")
        self.assertTrue(Path(env["OPENCODE_MCP_STATE"]).is_file())
        self.assertIn(
            "chrome-devtools-mcp@latest",
            Path(env["NPM_GLOBAL_STATE"]).read_text().splitlines(),
        )

    def test_ubuntu_optional_opencode_cli_install_failure_reports_combined_retry(self):
        env = self._environment("Linux")
        Path(env["APT_PACKAGES"]).write_text("zsh\ncurl\ngit\n")
        fonts = self.home / ".local/share/fonts"
        fonts.mkdir(parents=True)
        (fonts / "CaskaydiaCoveNerdFont-Regular.ttf").write_text("font")
        stub = self.root / "shims/opencode"
        original_stub = stub.read_bytes()
        stub.unlink()
        env["FAIL_NPM_PACKAGE"] = "@opencode/cli"
        self._install_hook()
        first = self._run(env, "--gui")
        self.assertEqual(first.returncode, 1, first.stdout + first.stderr)
        self.assertIn("OpenCode CLI installation and browser tools setup", first.stderr)
        self.assertIn("Retry: npm install --global @opencode/cli && bash", first.stderr)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "1\n")
        calls = Path(env["CALL_LOG"]).read_text().splitlines()
        self.assertIn("npm install --global @opencode/cli", calls)
        self.assertLess(
            calls.index("cli-install"),
            calls.index("npm install --global @opencode/cli"),
        )
        self.assertTrue((self.home / ".fzf/install").is_file())
        self.assertGreater(
            calls.index("fzf-install"),
            calls.index("npm install --global @opencode/cli"),
        )

        stub.write_bytes(original_stub)
        stub.chmod(0o755)
        env.pop("FAIL_NPM_PACKAGE", None)
        second = self._run(env, "--gui")
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "2\n")
        self.assertTrue(Path(env["OPENCODE_MCP_STATE"]).is_file())

    def test_ubuntu_optional_opencode_setup_failure_continues_independent_work(self):
        env = self._environment("Linux")
        Path(env["APT_PACKAGES"]).write_text("zsh\ncurl\ngit\n")
        fonts = self.home / ".local/share/fonts"
        fonts.mkdir(parents=True)
        (fonts / "CaskaydiaCoveNerdFont-Regular.ttf").write_text("font")
        env["FAIL_NPM_PACKAGE"] = "chrome-devtools-mcp@latest"
        self._install_hook()
        first = self._run(env, "--gui")
        self.assertEqual(first.returncode, 1, first.stdout + first.stderr)
        self.assertIn("Core setup completed, but optional steps failed:", first.stderr)
        self.assertIn("OpenCode browser tools setup", first.stderr)
        self.assertIn("Retry: bash ", first.stderr)
        self.assertIn("dotfiles-opencode-setup", first.stderr)
        self.assertNotIn("OpenCode CLI installation", first.stderr)
        self.assertNotIn("All done", first.stdout)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "1\n")
        calls = Path(env["CALL_LOG"]).read_text().splitlines()
        self.assertIn("npm install --global chrome-devtools-mcp@latest", calls)
        self.assertGreater(
            calls.index("npm install --global chrome-devtools-mcp@latest"),
            calls.index("cli-install"),
        )
        self.assertTrue((self.home / ".fzf/install").is_file())
        self.assertGreater(
            calls.index("fzf-install"),
            calls.index("npm install --global chrome-devtools-mcp@latest"),
        )

        env.pop("FAIL_NPM_PACKAGE", None)
        second = self._run(env, "--gui")
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "2\n")
        self.assertTrue(Path(env["OPENCODE_MCP_STATE"]).is_file())
        self.assertIn(
            "chrome-devtools-mcp@latest",
            Path(env["NPM_GLOBAL_STATE"]).read_text().splitlines(),
        )

    def test_required_cli_provisioning_failure_stops_before_optional_opencode(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text("\n".join(FORMULAS) + "\n")
        Path(env["BREW_CASKS"]).write_text("ghostty\nfont-caskaydia-cove-nerd-font\n")
        env["DOTFILES_CLI_INSTALL_EXIT"] = "29"
        self._install_hook()
        result = self._run(env, "--gui")
        self.assertEqual(result.returncode, 29, result.stdout + result.stderr)
        self.assertIn("required Mise-managed CLI provisioning failed (exit 29)", result.stderr)
        self.assertNotIn("optional steps failed", result.stderr)
        self.assertNotIn("All done", result.stdout)
        self.assertFalse(Path(env["HOOK_COUNT"]).exists())
        calls = Path(env["CALL_LOG"]).read_text().splitlines()
        self.assertIn("cli-install", calls)
        self.assertNotIn("npm install --global chrome-devtools-mcp@latest", calls)
        self.assertFalse(Path(env["OPENCODE_MCP_STATE"]).exists())

    def test_macos_keeps_configured_zsh_when_another_zsh_is_first_on_path(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text("\n".join(FORMULAS) + "\n")
        system_bin = self.root / "system-bin"
        system_bin.mkdir()
        self._write_shim(system_bin, "zsh", "exit 0")
        env["ZSH_PATH"] = str(system_bin / "zsh")
        result = self._run(env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = Path(env["CALL_LOG"]).read_text()
        self.assertNotIn("chsh ", calls)
        self.assertNotIn("sudo ", calls)

    def test_macos_changes_login_shell_when_it_is_not_zsh(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text("\n".join(FORMULAS) + "\n")
        system_bin = self.root / "system-bin"
        system_bin.mkdir()
        self._write_shim(system_bin, "bash", "exit 0")
        env["ZSH_PATH"] = str(system_bin / "bash")
        result = self._run(env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("sudo chsh -s", Path(env["CALL_LOG"]).read_text())

    def test_macos_skips_font_cask_when_font_files_already_exist(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text("\n".join(FORMULAS) + "\n")
        Path(env["BREW_CASKS"]).write_text("ghostty\n")
        fonts = self.home / "Library/Fonts"
        fonts.mkdir(parents=True)
        (fonts / "CaskaydiaCoveNerdFont-Bold.ttf").write_text("font")
        result = self._run(env, "--gui")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("font-caskaydia-cove-nerd-font", Path(env["CALL_LOG"]).read_text())

    def test_ubuntu_gui_installs_only_missing_packages_and_reruns_safely(self):
        env = self._environment("Linux")
        Path(env["APT_PACKAGES"]).write_text("zsh\ncurl\ngit\n")
        hook, hook_contents = self._install_hook()
        fonts = self.home / ".local/share/fonts"
        fonts.mkdir(parents=True)
        (fonts / "CaskaydiaCoveNerdFont-Regular.ttf").write_text("font")

        first = self._run(env, "--gui")
        self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "1\n")
        self.assertFalse((self.home / ".config/alacritty").exists())
        self.assertTrue((self.home / ".fzf/install").is_file())
        self.assertIn("fzf-install", Path(env["CALL_LOG"]).read_text())
        calls = Path(env["CALL_LOG"]).read_text().splitlines()
        self.assertEqual(sum(line.startswith("apt-get update") for line in calls), 2)
        self.assertIn("apt-get install -y ghostty", Path(env["CALL_LOG"]).read_text())
        self.assertIn("apt-get install -y mise", Path(env["CALL_LOG"]).read_text())
        self.assertEqual(sum(line.startswith("curl ") for line in calls), 1)
        self.assertTrue(Path(env["DOTFILES_MISE_APT_KEYRING"]).is_file())
        self.assertTrue(Path(env["DOTFILES_MISE_APT_SOURCE"]).is_file())
        self.assertNotIn("alacritty", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("snap ", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("cargo-binstall", Path(env["CALL_LOG"]).read_text())
        first_install = next(
            line for line in calls if line.startswith("apt-get install -y ") and "ghostty" not in line
        )
        self.assertNotIn(" zsh", first_install)
        self.assertNotIn(" curl", first_install)
        self.assertEqual(
            Path(env["NPM_GLOBAL_STATE"]).read_text().splitlines(),
            [
                "chrome-devtools-mcp@latest",
            ],
        )
        self.assertTrue(Path(env["OPENCODE_MCP_STATE"]).is_file())

        self._drift_zshrc()
        second = self._run(env, "--gui")
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertEqual(Path(env["HOOK_COUNT"]).read_text(), "2\n")
        calls = Path(env["CALL_LOG"]).read_text().splitlines()
        self.assertEqual(sum(line.startswith("apt-get update") for line in calls), 2)
        self.assertEqual(sum(line.startswith("apt-get install -y ") for line in calls), 4)
        self.assertEqual(sum(line.startswith("apt-get install -y ghostty") for line in calls), 1)
        self.assertEqual(sum(line.startswith("apt-get install -y mise") for line in calls), 1)
        self.assertEqual(sum(line.startswith("curl ") for line in calls), 1)
        self.assertEqual(Path(env["RUST_CLI_LOG"]).read_text().splitlines(), ["install", "install"])
        self.assertEqual(sum(line.startswith("git clone ") for line in calls), 1)
        self.assertEqual(sum(line.startswith("fzf-install") for line in calls), 1)
        self.assertNotIn("apt-get upgrade", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("ssh ", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("ssh-keygen ", Path(env["CALL_LOG"]).read_text())
        self.assertNotIn("chsh ", Path(env["CALL_LOG"]).read_text())
        self.assertEqual(hook.read_text(), hook_contents)

    def test_ubuntu_mise_apt_key_verification_failure_stops_bootstrap(self):
        env = self._environment("Linux")
        Path(env["APT_PACKAGES"]).write_text("zsh\ncurl\ngit\n")
        bad_key = self.root / "bad-mise-key.pub"
        bad_key.write_text("not the official Mise signing key\n")
        env["MISE_KEY_FIXTURE"] = str(bad_key)
        fonts = self.home / ".local/share/fonts"
        fonts.mkdir(parents=True)
        (fonts / "CaskaydiaCoveNerdFont-Regular.ttf").write_text("font")
        result = self._run(env, "--gui")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Mise APT signing key failed SHA-256 verification", result.stderr)
        self.assertNotIn("apt-get install -y mise", Path(env["CALL_LOG"]).read_text())
        self.assertFalse(Path(env["DOTFILES_MISE_APT_KEYRING"]).exists())
        self.assertNotIn("All done", result.stdout)

    def test_required_package_install_failure_stops_bootstrap(self):
        env = self._environment("Darwin")
        env["FAIL_BREW_INSTALL"] = "1"
        result = self._run(env)
        self.assertEqual(result.returncode, 43, result.stdout + result.stderr)
        self.assertNotIn("All done", result.stdout)
        self.assertIn("brew install", Path(env["CALL_LOG"]).read_text())

    def test_macos_default_setup_is_minimal_and_idempotent(self):
        env = self._environment("Darwin")
        Path(env["BREW_FORMULAS"]).write_text("\n".join(BASE_FORMULAS) + "\n")
        result = self._run(env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = Path(env["CALL_LOG"]).read_text()
        self.assertNotIn("brew install --cask codex", calls)
        self.assertNotIn("npm install", calls)
        self.assertNotIn("rustup", calls)
        self.assertNotIn("opencode", calls)
        self.assertNotIn("chrome-devtools", calls)
        self.assertFalse((self.home / ".pi").exists())
        self.assertFalse((self.home / ".config/ai").exists())
        self.assertFalse((self.home / ".config/opencode").exists())
        self.assertFalse((self.home / ".config/cd4a").exists())
        self.assertFalse((self.home / ".config/mise").exists())
        self.assertFalse((self.home / ".local/bin/dotfiles-cli-install").exists())
        self.assertFalse((self.home / ".local/bin/dotfiles-cli-update").exists())
        self.assertNotIn("mise", calls)
        self.assertNotIn("curl ", calls)
        self.assertTrue((self.home / ".zshrc").is_symlink())
        self.assertFalse((self.home / ".vimrc").exists())
        second = self._run(env)
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        second_calls = Path(env["CALL_LOG"]).read_text()
        self.assertEqual(second_calls.count("npm install"), 0)
        self.assertEqual(second_calls.count("brew install "), calls.count("brew install "))

    def test_obsolete_config_only_option_is_rejected_and_hidden_from_help(self):
        help_result = subprocess.run(
            [BASH, str(ROOT / "new.bash"), "--help"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(help_result.returncode, 0, help_result.stderr)
        self.assertNotIn("config-only", help_result.stdout)
        rejected = subprocess.run(
            [BASH, str(ROOT / "new.bash"), "--config-only"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(rejected.returncode, 64)
        self.assertIn("Unknown option: --config-only", rejected.stderr)


if __name__ == "__main__":
    unittest.main()
