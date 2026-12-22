import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class Cd4aConfigTests(unittest.TestCase):
    def test_keeps_background_defaults_without_a_shared_browser_endpoint(self):
        config = json.loads((ROOT / ".config/cd4a/config.json").read_text())
        self.assertTrue(config["backgroundNewPages"])
        self.assertNotIn("autoConnect", config)
        self.assertNotIn("browserUrl", config)


class GhosttyConfigTests(unittest.TestCase):
    def setUp(self):
        self.config = (ROOT / ".config/ghostty/config.ghostty").read_text()

    def test_starts_maximized_without_decorations(self):
        self.assertIn("maximize = true", self.config)
        self.assertIn("window-decoration = none", self.config)
        self.assertIn("window-save-state = never", self.config)
        self.assertNotIn("fullscreen = true", self.config)

    def test_keeps_theme_shell_font_and_keybinds(self):
        self.assertIn("background = #15141b", self.config)
        self.assertIn("selection-background = #29263c", self.config)
        self.assertIn("font-family = CaskaydiaCove Nerd Font Mono", self.config)
        self.assertIn(
            'command = /bin/zsh -l -c "zellij attach -c main || zellij"',
            self.config,
        )
        self.assertIn("keybind = super+n=unbind", self.config)
        self.assertIn("keybind = super+t=unbind", self.config)


class ZellijConfigTests(unittest.TestCase):
    def setUp(self):
        self.config = (ROOT / ".config/zellij/config.kdl").read_text()

    def test_keeps_custom_keybinds_and_default_mode(self):
        self.assertIn("keybinds clear-defaults=true", self.config)
        self.assertIn('default_mode "locked"', self.config)

    def test_keeps_status_bar_and_session_manager_aliases(self):
        self.assertIn('status-bar location="zellij:status-bar"', self.config)
        self.assertIn('session-manager location="zellij:session-manager"', self.config)

    def test_pins_dark_theme_for_always_dark_terminal(self):
        self.assertIn('explicit_theme_hue "dark"', self.config)


if __name__ == "__main__":
    unittest.main()
