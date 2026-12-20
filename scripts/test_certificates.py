"""Check certificate setup offline. Never contact a certificate authority."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import init_letsencrypt


class CertificateTests(unittest.TestCase):
    def test_arguments(self) -> None:
        valid = {
            "DOMAIN_NAME": "tickets.example.test",
            "CERTBOT_EMAIL": "ops@example.test",
        }
        with patch("subprocess.run") as run, patch("builtins.print"):
            for key, value in [
                ("DOMAIN_NAME", "invalid/host"),
                ("CERTBOT_EMAIL", "invalid"),
                ("APP_HTTP_PORT", "65536"),
                ("RSA_KEY_SIZE", "1024"),
                ("CERTBOT_STAGING", "maybe"),
            ]:
                with (
                    self.subTest(key=key),
                    patch.dict(os.environ, valid | {key: value}, clear=True),
                    self.assertRaises(SystemExit),
                ):
                    init_letsencrypt.main()
            run.assert_not_called()
            with patch.dict(os.environ, valid | {"CERTBOT_STAGING": "1"}, clear=True):
                init_letsencrypt.main()
            self.assertEqual(run.call_count, 2)
            self.assertIn("--staging", run.call_args_list[0].args[0])

    def test_private_identities(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "identities"
            env = os.environ | {"UPSTREAM_PKI_DIR": str(root)}
            command = ["scripts/init-upstream-pki.sh"]
            subprocess.run(command, env=env, check=True)
            ca = root / "ca/ca.key"
            original = ca.read_bytes()
            self.assertEqual(ca.stat().st_mode & 0o777, 0o600)
            for path, purpose in [
                ("proxy/client", "sslclient"),
                ("sidecar/server", "sslserver"),
            ]:
                key = (root / path).with_suffix(".key")
                self.assertEqual(key.stat().st_mode & 0o777, 0o600)
                subprocess.run(
                    [
                        "openssl",
                        "verify",
                        "-purpose",
                        purpose,
                        "-CAfile",
                        key.parent / "ca.crt",
                        key.with_suffix(".crt"),
                    ],
                    check=True,
                )
            retry = subprocess.run(command, env=env, capture_output=True, check=False)
            self.assertNotEqual(retry.returncode, 0)
            self.assertTrue(ca.read_bytes() == original)
