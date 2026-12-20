"""Obtain a certificate using Certbot's standalone HTTP-01 listener."""

import os
import re
import subprocess
import sys


def main() -> None:
    env = os.environ.copy()
    domain = env.get("DOMAIN_NAME", "")
    email = env.get("CERTBOT_EMAIL", "")
    if not domain or not email:
        sys.exit("Set DOMAIN_NAME and CERTBOT_EMAIL.")
    label = r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
    if len(domain) > 253 or not re.fullmatch(rf"{label}(?:\.{label})+", domain):
        sys.exit("DOMAIN_NAME must be a valid fully qualified DNS hostname.")
    if not re.fullmatch(r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}", email):
        sys.exit("CERTBOT_EMAIL must be a valid email address.")
    staging = env.get("CERTBOT_STAGING") or "0"
    size = env.get("RSA_KEY_SIZE") or "4096"
    port = env.get("APP_HTTP_PORT") or "80"
    if (
        staging not in {"0", "1"}
        or size not in {"2048", "3072", "4096"}
        or not re.fullmatch(r"[0-9]+", port)
        or not 1 <= int(port) <= 65535
    ):
        sys.exit("Invalid staging flag, RSA key size or HTTP port.")
    env["DOMAIN_NAME"] = domain
    compose = [
        "docker",
        "compose",
        "-f",
        env.get("COMPOSE_FILE") or "docker-compose.prod.yml",
        "run",
        "--rm",
        "--no-deps",
        "--entrypoint",
    ]
    subprocess.run(
        [
            *compose,
            "certbot",
            "-p",
            f"{port}:80",
            "certbot",
            "certonly",
            "--standalone",
            *(["--staging"] if staging == "1" else []),
            "--email",
            email,
            "-d",
            domain,
            "--rsa-key-size",
            size,
            "--agree-tos",
            "--no-eff-email",
            "--non-interactive",
            "--keep-until-expiring",
        ],
        env=env,
        check=True,
    )
    subprocess.run(
        [
            *compose,
            "sh",
            "certbot",
            "-c",
            """set -eu
            if [ ! -s /etc/nginx/certs/dhparam.pem ]; then
                umask 077
                openssl dhparam -out /etc/nginx/certs/dhparam.pem.tmp 2048
                mv /etc/nginx/certs/dhparam.pem.tmp /etc/nginx/certs/dhparam.pem
            fi
            """,
        ],
        env=env,
        check=True,
    )
    print("Certificate ready. Start or reload the production NGINX service.")


if __name__ == "__main__":
    main()
