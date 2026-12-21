"""Check browser network selection without starting a Compose project."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from check_compose import ROOT, browser_command

ORIGIN = "https://tickets.example.test:12345"


class BrowserNetworkTests(unittest.TestCase):
    def test_selection(self) -> None:
        direct = ["node", "frontend/check-browser.ts", ORIGIN]
        with patch.dict(os.environ, {}, clear=True):
            self.assertEqual(
                browser_command(ORIGIN),
                ["scripts/browser-isolated.sh", "12345", *direct],
            )
            os.environ["SIMPLETICKETS_BROWSER_ISOLATION"] = "0"
            self.assertEqual(browser_command(ORIGIN), direct)
            os.environ["SIMPLETICKETS_BROWSER_ISOLATION"] = "invalid"
            with self.assertRaises(ValueError):
                browser_command(ORIGIN)

    def test_unavailable_namespace_and_failure_propagation(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            # Simulate a host without socat or namespace support.
            command = [
                "/bin/bash",
                str(ROOT / "scripts/browser-isolated.sh"),
                "12345",
                "/bin/bash",
                "-c",
                "echo called >> calls; exit 42",
            ]
            for mode, expected in [("1", 1), ("auto", 42)]:
                result = subprocess.run(
                    command,
                    cwd=work,
                    env={"PATH": work, "SIMPLETICKETS_BROWSER_ISOLATION": mode},
                    capture_output=True,
                    check=False,
                )
                self.assertEqual(result.returncode, expected)
            self.assertEqual((Path(work) / "calls").read_text(), "called\n")
