"""Exercise both Compose entry points with disposable projects and no live ACME calls."""

import hashlib
import json
import os
import re
import secrets
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOMAIN = "tickets.example.test"
CERTIFICATE = """
set -eu
folder=/etc/letsencrypt/live/$DOMAIN_NAME
mkdir -p "$folder"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$folder/privkey.pem" \
    -out "$folder/fullchain.pem" -subj "/CN=$DOMAIN_NAME" \
    -addext "subjectAltName=DNS:$DOMAIN_NAME" -days 1 2>/dev/null
cp "$folder/fullchain.pem" "$folder/chain.pem"
openssl dhparam -dsaparam -out /etc/nginx/certs/dhparam.pem 2048 2>/dev/null
"""


def exercise(work: Path, production: bool) -> tuple[set[str], set[str]]:
    mode = "prod" if production else "dev"
    service = "nginx" if production else "assets"
    project = f"st-check-{mode}-{secrets.token_hex(6)}"
    env = os.environ | {
        "COMPOSE_PARALLEL_LIMIT": "1",
        "DOMAIN_NAME": DOMAIN,
        "ADMIN_NETWORK": "192.0.2.0/24",
        "UPSTREAM_PKI_DIR": str(work / "pki"),
        "YESOD_ADMIN_EMAIL": "admin@example.test",
        "YESOD_ADMIN_PASSWORD": secrets.token_hex(24),
        "POSTGRES_PASSWORD": secrets.token_hex(24),
    }
    port = "8443" if production else "8080"
    override = work / "ports.yml"
    override.write_text(
        f'services:\n  nginx:\n    ports: !override ["127.0.0.1::{port}"]\n'
    )
    base = [
        "docker",
        "compose",
        "--env-file",
        os.devnull,
        "-p",
        project,
        "-f",
        f"docker-compose.{mode}.yml",
        "-f",
        str(override),
    ]

    def compose(*args: str, capture: bool = False) -> str:
        return (
            subprocess.run(
                [*base, *args],
                cwd=ROOT,
                env=env,
                text=True,
                stdout=subprocess.PIPE if capture else None,
                check=True,
            ).stdout
            or ""
        )

    def nginx(command: str) -> str:
        return compose(
            "exec", "-T", "nginx", "sh", "-ec", command, capture=True
        ).strip()

    def up() -> str:
        if production:
            compose("build", "web", "nginx")
        build = [] if production else ["--build"]
        compose("up", *build, "-d", "--wait", "--wait-timeout", "150")
        published = (
            compose("port", "nginx", port, capture=True).strip().rsplit(":", 1)[1]
        )
        return (
            f"https://{DOMAIN}:{published}"
            if production
            else f"http://127.0.0.1:{published}"
        )

    def request(path: str, status: int = 200) -> bytes:
        header = work / "headers"
        tls = (
            [
                "--resolve",
                f"{DOMAIN}:{origin.rsplit(':', 1)[1]}:127.0.0.1",
                "--cacert",
                str(work / "test.crt"),
            ]
            if production
            else []
        )
        data = subprocess.check_output(
            [
                "curl",
                "--noproxy",
                "*",
                "-sS",
                "--max-time",
                "12",
                "--retry",
                "3",
                "--retry-connrefused",
                *tls,
                "-D",
                str(header),
                origin + path,
            ]
        )
        headers = header.read_text().lower()
        assert headers.splitlines()[0].split()[1] == str(status), (
            path,
            headers.splitlines()[0],
        )
        assert "x-content-type-options: nosniff" in headers
        assert "content-security-policy:" in headers
        if production:
            assert "strict-transport-security:" in headers
        if status != 200:
            assert b'id="app"' not in data and "immutable" not in headers
        elif path == "/api/csrf":
            assert "cache-control: no-store" in headers and "set-cookie:" in headers
            if production:
                assert "secure" in headers and "samesite=lax" in headers
        elif path.startswith("/static/"):
            assert "immutable" in headers and "max-age=31536000" in headers
            assert b'id="app"' not in data and "set-cookie:" not in headers
        elif path in ("/", "/login", "/signup", "/tickets", "/calendar", "/admin"):
            assert "cache-control: no-store" in headers and "set-cookie:" not in headers
            assert "content-type: text/html" in headers and b'id="app"' in data
        return data

    def bundle() -> set[str]:
        html = request("/")
        assert (
            nginx("sha256sum /srv/www/static/dist/index.html").split()[0]
            == hashlib.sha256(html).hexdigest()
        )
        for route in ("/login", "/signup", "/tickets", "/calendar"):
            assert request(route) == html
        if production:
            request("/admin", 403)
            request("/api/admin/users", 403)
        else:
            assert request("/admin") == html
        paths = set(
            re.findall(r'"/static/dist/assets/([A-Za-z0-9_.-]+)"', html.decode())
        )
        assert all(any(name.endswith(ext) for name in paths) for ext in (".js", ".css"))
        for name in paths:
            contents = request("/static/dist/assets/" + name)
            assert (
                nginx("sha256sum /srv/www/static/dist/assets/" + name).split()[0]
                == hashlib.sha256(contents).hexdigest()
            )
        return paths

    try:
        if production:
            subprocess.run(["scripts/init-upstream-pki.sh"], env=env, check=True)
            compose(
                "run",
                "--rm",
                "--no-deps",
                "--entrypoint",
                "sh",
                "certbot",
                "-ec",
                CERTIFICATE,
            )
        origin = up()
        if production:
            compose("cp", "nginx:/etc/nginx/tls/fullchain.pem", str(work / "test.crt"))
        nginx(
            'test "$(id -u)" = 101 && test ! -w /srv/www/static/dist/index.html && ! command -v node'
        )
        owner = nginx("stat -c %u /srv/www/static/dist/index.html")
        assert owner == ("0" if production else "1000")
        if production:
            assert (
                nginx("stat -c %u:%g:%a /srv/www/static/dist/index.html") == "0:101:440"
            )
        compose(
            "exec",
            "-T",
            "web",
            "sh",
            "-ec",
            'test "$(id -u)" = 33 && test ! -e /app/static',
        )
        original = bundle()
        compose(
            "exec",
            "-T",
            "web",
            "sh",
            "-ec",
            'test "$(curl -s -o /dev/null -w %{http_code} http://127.0.0.1:3000/static/dist/index.html)" = 404',
        )
        for path in ("/unknown", "/static/dist/assets/missing.js", "/api/unknown"):
            request(path, 404)
        assert b'id="app"' not in request("/auth/login")
        assert json.loads(request("/api/csrf")) == {
            "header": "x-xsrf-token",
            "cookie": "XSRF-TOKEN",
        }
        subprocess.run(
            ["node", "frontend/check-browser.ts", origin], env=env, check=True
        )

        # Exercise a genuine Vite rebuild without modifying the working checkout.
        context = work / "updated"
        context.mkdir()
        for name in (
            "Dockerfile",
            ".dockerignore",
            "config/nginx/nginx.prod.conf.template",
            "config/nginx/docker-entrypoint-tls.sh",
        ):
            (context / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / name, context / name)
        shutil.copytree(
            ROOT / "frontend",
            context / "frontend",
            ignore=shutil.ignore_patterns("node_modules", "dist", "coverage"),
        )
        with (context / "frontend/src/main.ts").open("a") as source:
            source.write('\ndocument.documentElement.dataset.build = "updated";\n')
        update = work / "update.yml"
        update.write_text(
            json.dumps({"services": {service: {"build": {"context": str(context)}}}})
        )
        base.extend(["-f", str(update)])
        origin = up()
        updated = bundle()
        assert original - updated, "Update did not change the script hash"
        for old in original - updated:
            request("/static/dist/assets/" + old, 404)
        compose("stop", "--timeout", "3", "web")
        assert bundle() == updated
        print(
            f"{mode} passed fresh build, browser session, bundle update and static serving with Yesod offline"
        )
        return original, updated
    finally:
        compose(
            "down", "--volumes", "--rmi", "local", "--remove-orphans", "--timeout", "3"
        )


if __name__ == "__main__":
    os.chdir(ROOT)
    results = []
    for production in (False, True):
        with tempfile.TemporaryDirectory(prefix=".nginx-test.", dir=ROOT) as folder:
            results.append(exercise(Path(folder), production))
    assert results[0] == results[1], "Dev and production published different bundles"
