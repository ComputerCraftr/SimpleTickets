"""Validate proxy configurations using isolated, disposable certificates."""

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

root = Path.cwd()
with tempfile.TemporaryDirectory(prefix=".nginx-test.", dir=root) as directory:
    task = Path(directory)
    tls = task / "tls"
    tls.mkdir()
    subprocess.run(
        [
            "openssl",
            "req",
            "-x509",
            "-newkey",
            "rsa:2048",
            "-nodes",
            "-keyout",
            str(tls / "privkey.pem"),
            "-out",
            str(tls / "fullchain.pem"),
            "-days",
            "1",
            "-subj",
            "/CN=example.org",
        ],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    shutil.copyfile(tls / "fullchain.pem", tls / "chain.pem")
    subprocess.run(
        ["openssl", "dhparam", "-dsaparam", "-out", str(tls / "dhparam.pem"), "2048"],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    upstream = task / "upstream"
    subprocess.run(
        ["scripts/init-upstream-pki.sh"],
        env={**os.environ, "UPSTREAM_PKI_DIR": str(upstream)},
        check=True,
        stdout=subprocess.DEVNULL,
    )
    template = (root / "config/nginx/nginx.prod.conf.template").read_text()
    config = task / "nginx.conf"
    config.write_text(
        template.replace("${DOMAIN_NAME}", "example.org").replace(
            "${ADMIN_NETWORK}", "192.0.2.0/24"
        )
    )
    for path in (task, tls, upstream, upstream / "proxy"):
        path.chmod(0o755)
    for path in (*tls.iterdir(), *(upstream / "proxy").iterdir()):
        path.chmod(0o644)
    base = [
        "docker",
        "run",
        "--rm",
        "--user",
        "101:101",
        "--read-only",
        "--cap-drop",
        "ALL",
        "--security-opt",
        "no-new-privileges",
        "--tmpfs",
        "/tmp:uid=101,gid=101,mode=0700",
        "--entrypoint",
        "nginx",
        "--add-host",
        "web:127.0.0.1",
    ]
    subprocess.run(
        [
            *base,
            "-v",
            f"{root}/config/nginx/nginx.conf:/etc/nginx/nginx.conf:ro",
            "nginx:alpine",
            "-t",
        ],
        check=True,
    )
    subprocess.run(
        [
            *base,
            "-v",
            f"{config}:/etc/nginx/nginx.conf:ro",
            "-v",
            f"{tls}:/etc/nginx/tls:ro",
            "-v",
            f"{upstream}/proxy:/etc/nginx/proxy-tls:ro",
            "nginx:alpine",
            "-t",
        ],
        check=True,
    )
