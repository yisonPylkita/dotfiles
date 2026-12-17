import json
import os
import sqlite3
import subprocess
import tempfile
import unittest
from pathlib import Path

FORK = Path(__file__).resolve().parents[1] / "bin/zellij-fork"
FIRST = "01a28656-b014-7730-b2fc-899c90000001"
SECOND = "01a28656-b015-7730-b2fc-899c90000002"


class ZellijForkTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        self.cwd = self.home / "shared checkout"
        self.cwd.mkdir()
        zellij = self.home / "zellij"
        zellij.write_text(
            "#!/bin/sh\n"
            'case "$2" in\n'
            '  list-panes) printf "%s" "$PANES" ;;\n'
            '  new-pane) printf "%s\\n" "$@" ;;\n'
            "  *) exit 1 ;;\n"
            "esac\n"
        )
        zellij.chmod(0o700)
        self.db = sqlite3.connect(self.home / "state_5.sqlite")
        self.addCleanup(self.db.close)
        self.db.execute("CREATE TABLE threads (id TEXT, cwd TEXT, archived INTEGER)")
        self.db.executemany(
            "INSERT INTO threads VALUES (?, ?, 0)",
            [(i, str(self.cwd)) for i in (FIRST, SECOND)],
        )
        self.panes = [
            {
                "id": i,
                "title": f"repo | {thread[:29]}...",
                "program_status": [{"app": "codex"}],
                "is_plugin": False,
                "exited": False,
            }
            for i, thread in enumerate((FIRST, SECOND))
        ]

    def fork(self, origin):
        self.db.commit()
        env = dict(
            os.environ,
            PATH=f"{self.home}:{os.environ['PATH']}",
            CODEX_HOME=str(self.home),
            PANES=json.dumps(self.panes),
            ZELLIJ_ORIGIN_PANE_ID=origin,
        )
        return subprocess.run(
            [FORK], check=False, env=env, capture_output=True, text=True, timeout=5
        )

    def test_selects_each_origin_in_the_same_checkout(self):
        for i, thread in enumerate((FIRST, SECOND)):
            result = self.fork(f"terminal_{i}")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(
                result.stdout.splitlines(),
                [
                    "action",
                    "new-pane",
                    "--direction",
                    "right",
                    "--cwd",
                    str(self.cwd),
                    "--",
                    "codex",
                    "fork",
                    thread,
                ],
            )

    def test_ignores_ambiguous_stale_or_missing_identity(self):
        self.db.execute(
            "INSERT INTO threads VALUES (?, ?, 0)", (FIRST[:-1] + "3", str(self.cwd))
        )
        self.panes[1]["program_status"] = []
        for origin in ("terminal_0", "terminal_1", "plugin_0", "terminal_2", ""):
            with self.subTest(origin=origin):
                result = self.fork(origin)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertNotIn("Traceback", result.stderr)

    def test_requires_an_available_session_and_its_directory(self):
        self.panes[0]["title"] = f"repo | {FIRST}"
        self.assertIn(FIRST, self.fork("terminal_0").stdout)
        self.db.execute("UPDATE threads SET archived = 1 WHERE id = ?", (FIRST,))
        self.assertEqual(self.fork("terminal_0").stdout, "")
        self.cwd.rmdir()
        self.assertEqual(self.fork("terminal_1").stdout, "")
