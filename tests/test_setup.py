"""Exercise setup in a temporary home. Stub the build, network, driver and app launch."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform == "darwin", "setup uses macOS tools")
class SetupTests(unittest.TestCase):
    def setUp(self):
        self.home = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.repo = self.home / "source & tests"
        (self.repo / "scripts").mkdir(parents=True)
        shutil.copy(ROOT / "setup.sh", self.repo)
        shutil.copy(ROOT / "scripts/doctor.sh", self.repo / "scripts")
        self.key = self.home / "Library/Application Support/Approver/api_key"
        self.opened = self.home / "opened"
        self.script(self.repo / "build.sh", 'exit 0')
        self.script(self.repo / ".venv/bin/python", """
          [ "${ANTHROPIC_API_KEY:-}" = example ] || [ -e "$HOME/session" ] ||
            [ -s "$HOME/Library/Application Support/Approver/api_key" ]
        """)
        self.bin = self.home / ".local/bin"
        self.script(self.bin / "open", 'touch "$HOME/opened"')
        self.script(self.bin / "ant", 'exit 1')
        self.script(self.bin / "cua-driver", """
          [ "$2" = status ] || exit 1
          printf '{"screen_recording":%s,"accessibility":true}' "$GRANTED"
        """)

    def script(self, path, contents):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("#!/bin/sh\n" + contents)
        path.chmod(0o700)

    def setup(self, key="example", granted=True):
        return subprocess.run(
            ["/bin/bash", "setup.sh"], cwd=self.repo, text=True, capture_output=True,
            input=key + "\n", timeout=10,
            env={"HOME": str(self.home), "PATH": "/usr/bin:/bin", "GRANTED": str(granted).lower(),
                 "ANTHROPIC_API_KEY": "example", "APPROVER_INSTALL_DIR": str(self.home / "Applications")},
        )

    def test_shell_key_alone_is_insufficient_and_setup_is_repeatable(self):
        result = self.setup()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.key.read_text(), "example")
        self.assertEqual(self.key.stat().st_mode & 0o777, 0o600)
        self.assertNotIn("example", result.stdout + result.stderr)
        self.assertTrue(self.opened.exists())
        self.assertEqual(self.setup(key="bad").returncode, 0)
        self.assertEqual(self.key.read_text(), "example")

    def test_browser_login_without_saving_a_key(self):
        self.script(self.bin / "ant", """
          [ "$*" = "auth login" ] && touch "$HOME/session"
        """)
        result = self.setup(key="")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(self.opened.exists())
        self.assertFalse(self.key.exists())

    def test_invalid_key_is_not_saved(self):
        self.assertNotEqual(self.setup(key="bad").returncode, 0)
        self.assertFalse(self.key.exists())
        self.assertFalse(self.opened.exists())

    def test_incomplete_permissions_stop_before_launch(self):
        result = self.setup(granted=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Both permissions are required", result.stdout)
        self.assertFalse(self.opened.exists())
