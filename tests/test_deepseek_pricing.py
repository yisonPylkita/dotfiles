import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NODE = shutil.which("node")


class DeepSeekPricingTests(unittest.TestCase):
    @unittest.skipUnless(NODE, "node is unavailable")
    def test_node_schedule_suite(self):
        result = subprocess.run(
            [NODE, "--test", "tests/deepseek-pricing.test.mjs"],
            cwd=ROOT,
            text=True,
            capture_output=True,
            timeout=30,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
