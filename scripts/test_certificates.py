"""Check certificate setup offline. Never contact a certificate authority."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import init_letsencrypt
from check_deploy import compose_environment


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
            self.assertEqual(run.call_count, 3)
            start, issue, cleanup = (call.args[0] for call in run.call_args_list)
            self.assertEqual(start[-2:], ["--wait", "acme-bootstrap"])
            self.assertIn("--staging", issue)
            self.assertIn("--webroot", issue)
            self.assertNotIn("-p", issue)
            self.assertEqual(cleanup[-3:], ["rm", "-sf", "acme-bootstrap"])

    def test_production_isolation(self) -> None:
        config = json.loads(
            subprocess.check_output(
                [
                    "docker",
                    "compose",
                    "--env-file",
                    os.devnull,
                    "-f",
                    "docker-compose.prod.yml",
                    "--profile",
                    "bootstrap",
                    "config",
                    "--format",
                    "json",
                ],
                env=compose_environment(),
            )
        )
        services = config["services"]
        renewal = services["certbot"]
        self.assertEqual(set(renewal["networks"]), {"acme"})
        self.assertFalse(renewal.get("ports"))
        self.assertEqual(config["networks"]["acme"]["driver"], "bridge")
        self.assertFalse(config["networks"]["acme"].get("internal"))
        for name, service in services.items():
            if name != "certbot":
                self.assertNotIn("acme", service.get("networks", {}))
        self.assertEqual(
            {m["target"]: Path(m["source"]).name for m in renewal["volumes"]},
            {
                "/var/www/certbot": "certbot_www",
                "/etc/letsencrypt": "certbot_conf",
                "/staged/public": "nginx_tls_public",
                "/stage-certificates.sh": "stage-certificates.sh",
                "/renew-certificates.sh": "renew-certificates.sh",
            },
        )
        edge_volumes = {m["source"] for m in services["nginx"]["volumes"]}
        renewal_volumes = {m["source"] for m in renewal["volumes"]}
        self.assertEqual(
            edge_volumes & renewal_volumes, {"certbot_www", "nginx_tls_public"}
        )
        self.assertTrue(all(m["read_only"] for m in services["nginx"]["volumes"]))
        self.assertEqual(services["web"]["environment"]["YESOD_HOST"], "127.0.0.1")
        self.assertEqual(services["upstream-tls"]["network_mode"], "service:web")
        for role, consumer in [("proxy", "nginx"), ("sidecar", "upstream-tls")]:
            job = services["stage-" + role]
            self.assertEqual(job["network_mode"], "none")
            self.assertTrue(job["read_only"])
            mounts = {m["target"]: m for m in job["volumes"]}
            self.assertEqual(
                set(mounts), {"/input", "/staged/identity", "/stage-certificates.sh"}
            )
            self.assertTrue(mounts["/input"]["read_only"])
            self.assertEqual(Path(mounts["/input"]["source"]).name, role)
            volume = "nginx_tls_" + role
            self.assertEqual(mounts["/staged/identity"]["source"], volume)
            access = {
                name: mount.get("read_only", False)
                for name, service in services.items()
                for mount in service.get("volumes", [])
                if mount["source"] == volume
            }
            self.assertEqual(access, {"stage-" + role: False, consumer: True})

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
