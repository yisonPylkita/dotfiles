import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NODE = shutil.which("node")


class AgentChromeTests(unittest.TestCase):
    @unittest.skipUnless(NODE, "node is unavailable")
    def test_browser_wrapper(self):
        result = subprocess.run(
            [NODE, "--test", "tests/ai-chrome.test.cjs"],
            cwd=ROOT,
            timeout=30,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
