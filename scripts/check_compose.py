"""Exercise both Compose entry points with disposable projects and no live ACME calls."""

import hashlib
import json
import os
import re
import secrets
import shutil
import socket
import ssl
import subprocess
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

from check_deploy import DEPLOY, compose_environment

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
mkdir -p /var/www/certbot/.well-known/acme-challenge
printf 'local-token' > /var/www/certbot/.well-known/acme-challenge/check
"""


def browser_command(origin: str) -> list[str]:
    command = ["node", "frontend/check-browser.ts", origin]
    mode = os.environ.get("SIMPLETICKETS_BROWSER_ISOLATION", "auto")
    if mode == "0":
        return command
    if mode not in {"1", "auto"}:
        raise ValueError("SIMPLETICKETS_BROWSER_ISOLATION must be auto, 0 or 1")
    port = urlsplit(origin).port
    if port is None:
        raise ValueError("Browser isolation requires an explicit port")
    return ["scripts/browser-isolated.sh", str(port), *command]


def exercise(work: Path, production: bool) -> tuple[set[str], set[str]]:
    mode = "prod" if production else "dev"
    service = "nginx" if production else "assets"
    project = f"st-check-{mode}-{secrets.token_hex(6)}"
    env = compose_environment() | {
        "COMPOSE_PARALLEL_LIMIT": "1",
        "DOMAIN_NAME": DOMAIN,
        "UPSTREAM_PKI_DIR": str(work / "pki"),
    }
    port = "8443" if production else "8080"
    override = work / "ports.yml"
    ports = [f"127.0.0.1::{port}"]
    if production:
        ports.append("127.0.0.1::8080")
    override.write_text(
        f"services:\n  nginx:\n    ports: !override {json.dumps(ports)}\n"
    )
    if production:
        with override.open("a") as target:
            target.write(
                '  acme-bootstrap:\n    ports: !override ["127.0.0.1::8080"]\n'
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

    def compose(
        *args: str, capture: bool = False, overrides: dict[str, str] | None = None
    ) -> str:
        return (
            subprocess.run(
                [*base, *args],
                cwd=ROOT,
                env=env | (overrides or {}),
                text=True,
                stdout=subprocess.PIPE if capture else None,
                check=True,
            ).stdout
            or ""
        )

    def check_challenge(service_name: str) -> None:
        address = compose("port", service_name, "8080", capture=True).strip()
        assert (
            subprocess.check_output(
                [
                    "curl",
                    "--noproxy",
                    "*",
                    # A published TCP port can reset before the first worker accepts.
                    "--retry",
                    "3",
                    "--retry-all-errors",
                    "--retry-max-time",
                    "10",
                    "--fail",
                    "-sS",
                    "--max-time",
                    "10",
                    "-H",
                    f"Host: {DOMAIN}",
                    f"http://{address}/.well-known/acme-challenge/check",
                ]
            )
            == b"local-token"
        )

    def nginx(command: str) -> str:
        return compose(
            "exec", "-T", "nginx", "sh", "-ec", command, capture=True
        ).strip()

    def app_query(sql: str) -> str:
        return compose(
            "exec",
            "-T",
            "-e",
            "PGPASSWORD",
            "db",
            "psql",
            "-XAt",
            "-v",
            "ON_ERROR_STOP=1",
            "-h",
            "127.0.0.1",
            "-U",
            "simpletickets_app",
            "-d",
            "simple_tickets",
            "-c",
            sql,
            capture=True,
        ).strip()

    def verify_production_db() -> None:
        assert (
            compose(
                "exec", "-T", "web", "printenv", "YESOD_PGUSER", capture=True
            ).strip()
            == "simpletickets_app"
        )
        role = app_query("""
            SELECT current_user = 'simpletickets_app'
                AND NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolbypassrls
                         OR rolreplication)
                AND NOT pg_has_role('simpletickets_schema_owner', 'MEMBER')
                AND NOT has_database_privilege(current_database(), 'CREATE')
                AND NOT has_database_privilege(current_database(), 'TEMPORARY')
                AND NOT has_schema_privilege('public', 'CREATE')
                AND NOT EXISTS (
                    SELECT FROM pg_class
                    WHERE relnamespace = 'public'::regnamespace
                    AND relowner = (SELECT oid FROM pg_roles WHERE rolname = current_user)
                )
                AND NOT has_table_privilege('public.schema_migrations',
                                            'INSERT, UPDATE, DELETE, TRUNCATE')
                AND NOT has_table_privilege('public.ticket', 'TRUNCATE, REFERENCES, TRIGGER')
                AND EXISTS (
                    SELECT FROM pg_stat_activity
                    WHERE usename = current_user AND pid <> pg_backend_pid()
                      AND datname = current_database()
                )
            FROM pg_roles WHERE rolname = current_user
            """)
        assert role == "t", (
            "Runtime database role is not restricted or web is not using it"
        )
        assert (
            app_query("SELECT version FROM public.schema_migrations ORDER BY version")
            == "1\n2\n3\n4"
        )

    def verify_schema_drift() -> None:
        # Persistent's information_schema reads need owner visibility into FKs.
        # This test-only one-shot process must not change the web service login.
        compose(
            "run",
            "--rm",
            "--no-deps",
            "--entrypoint",
            "/app/bin/simple-tickets",
            "-e",
            "YESOD_PGUSER=simple_tickets",
            "-e",
            "YESOD_PGPASS",
            "web",
            "--check-schema-drift",
            overrides={"YESOD_PGPASS": env["POSTGRES_PASSWORD"]},
        )

    def up() -> str:
        if production:
            compose("build", "nginx")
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

    def request(
        path: str,
        status: int = 200,
        accept: str | None = None,
        encoding: str | None = None,
        method: str = "GET",
    ) -> bytes:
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
        body = work / "body"
        subprocess.run(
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
                "-X",
                method,
                *(["-H", f"Accept-Encoding: {accept}"] if accept else []),
                "-D",
                str(header),
                "-o",
                str(body),
                origin + path,
            ],
            check=True,
        )
        # curl records every attempt in the header dump, including retried 502s.
        headers = header.read_text().rstrip().rsplit("\n\n", 1)[-1].lower()
        data = body.read_bytes()
        assert headers.splitlines()[0].split()[1] == str(status), (
            path,
            headers.splitlines()[0],
        )
        assert re.findall(r"^content-encoding: (.+)$", headers, re.MULTILINE) == (
            [encoding] if encoding else []
        ), (path, accept, encoding)
        assert "referrer-policy: strict-origin-when-cross-origin" in headers
        assert "server: nginx/" not in headers and "x-powered-by:" not in headers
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
            assert "vary: accept-encoding" in headers
            if path.endswith(".js"):
                assert "content-type: application/javascript" in headers
            elif path.endswith(".css"):
                assert "content-type: text/css" in headers
            assert "immutable" in headers and "max-age=31536000" in headers
            assert b'id="app"' not in data and "set-cookie:" not in headers
        elif path in (
            "/",
            "/login",
            "/signup",
            "/tickets",
            "/inventory",
            "/calendar",
            "/admin",
        ):
            assert "cache-control: no-store" in headers and "set-cookie:" not in headers
            assert "content-type: text/html" in headers and b'id="app"' in data
        return data

    def bundle() -> set[str]:
        html = request("/")
        assert (
            nginx("sha256sum /srv/www/static/dist/index.html").split()[0]
            == hashlib.sha256(html).hexdigest()
        )
        for route in (
            "/login",
            "/signup",
            "/tickets",
            "/profile",
            "/inventory",
            "/calendar",
        ):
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
        checksums = nginx("sha256sum /srv/www/static/dist/assets/*")
        digests = {
            line.split()[1].removeprefix("/srv/www"): line.split()[0]
            for line in checksums.splitlines()
        }
        for name in paths:
            path = "/static/dist/assets/" + name
            contents = request(path)
            assert digests[path] == hashlib.sha256(contents).hexdigest()
            if not name.endswith((".js", ".css")):
                continue
            variants = {"identity": contents}
            for encoding, suffix, decoder in (
                ("br", ".br", "brotliDecompressSync"),
                ("gzip", ".gz", "gunzipSync"),
            ):
                raw = request(path, accept=encoding, encoding=encoding)
                assert digests[path + suffix] == hashlib.sha256(raw).hexdigest()
                decoded = subprocess.run(
                    [
                        "node",
                        "-e",
                        f"process.stdout.write(require('node:zlib').{decoder}(require('node:fs').readFileSync(0)))",
                    ],
                    input=raw,
                    capture_output=True,
                    check=True,
                ).stdout
                assert decoded == contents
                variants[encoding] = raw
                request(path + suffix, 404, "br, gzip")
            for accept, selected in (
                ("br, gzip", "br"),
                ("br;q=0.2, gzip", "gzip"),
                ("identity", None),
                ("zstd", None),
                ("br;q=0,gzip;q=0", None),
            ):
                assert (
                    request(path, 200, accept, selected)
                    == variants[selected or "identity"]
                )
            request(path, 406, "*;q=0")
        return paths

    try:
        if production:
            compose("up", "-d", "--wait", "db")
            compose(*DEPLOY, "provision")
            compose("build", "web")
            missing = subprocess.run(
                [*base, "run", "--rm", "--no-deps", "-T", "web"],
                env=env,
                cwd=ROOT,
                capture_output=True,
                text=True,
                check=False,
                timeout=60,
            )
            assert missing.returncode != 0 and "Missing public.schema_migrations" in (
                missing.stdout + missing.stderr
            ), "Web must refuse a database without the reviewed migration"
            compose(*DEPLOY, "migrate")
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
            try:
                compose("up", "-d", "--wait", "acme-bootstrap")
                check_challenge("acme-bootstrap")
            finally:
                compose("rm", "-sf", "acme-bootstrap")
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
        for role in ["nginx", "upstream-tls"] if production else ["nginx"]:
            edge = production and role == "nginx"
            config = "/tmp/nginx.conf" if edge else "/etc/nginx/nginx.conf"
            keys = (
                "/etc/nginx/tls/privkey.pem /etc/nginx/proxy-tls/client.key"
                if edge
                else "/etc/nginx/upstream-tls/server.key"
                if production
                else ""
            )
            effective = compose(
                "exec", "-T", role, "nginx", "-T", "-c", config, capture=True
            )
            for directive in (
                "server_tokens off;",
                "gzip off;",
                "send_timeout 10s;",
                "keepalive_timeout 10s;",
                "client_body_timeout 10s;",
                "client_header_timeout 10s;",
                "client_max_body_size 2m;",
                "large_client_header_buffers 4 8k;",
                "error_log /dev/stderr info;",
                "access_log /dev/stdout main;",
                "proxy_hide_header X-Powered-By;",
            ):
                assert directive in effective, directive
            assert effective.count("load_module ") == int(role == "nginx")
            if production:
                for directive in (
                    "ssl_protocols TLSv1.3;",
                    "ssl_session_tickets on;",
                    "ssl_ecdh_curve X25519:secp384r1;",
                    "proxy_ssl_verify on;" if edge else "ssl_verify_client on;",
                ):
                    assert directive in effective, directive
            print(
                mode,
                role,
                "nginx -T SHA256",
                hashlib.sha256(effective.encode()).hexdigest(),
            )
            compose(
                "exec",
                "-T",
                role,
                "sh",
                "-ec",
                f"""
                nginx -v
                id
                test "$(id -u)" = 101
                grep -E '^CapEff:[[:space:]]+0+$' /proc/1/status
                grep -E '^NoNewPrivs:[[:space:]]+1$' /proc/1/status
                cat /etc/apk/repositories
                stat -c '%n %u:%g:%a' /etc/nginx {config} /tmp /tmp/nginx.pid {keys}
                for key in {keys}; do test "$(stat -c %u:%g:%a "$key")" = 101:101:400; done
            """,
            )
        if production:
            check_challenge("nginx")
            request("/api/health")
            # Exercise the renewal hook without contacting an ACME authority.
            compose("exec", "-T", "certbot", "sh", "/stage-certificates.sh")
            nginx("nginx -c /tmp/nginx.conf -s reload")
            request("/api/health")
            http_port = (
                compose("port", "nginx", "8080", capture=True).strip().rsplit(":", 1)[1]
            )
            redirect = subprocess.check_output(
                [
                    "curl",
                    "--noproxy",
                    "*",
                    "-sS",
                    "-o",
                    os.devnull,
                    "-w",
                    "%{http_code} %{redirect_url}",
                    "-H",
                    f"Host: {DOMAIN}",
                    f"http://127.0.0.1:{http_port}/tickets",
                ],
                text=True,
            )
            assert redirect == f"301 https://{DOMAIN}/tickets", redirect
            ctx = ssl.create_default_context(cafile=str(work / "test.crt"))
            ctx.minimum_version = ssl.TLSVersion.TLSv1_3
            with (
                socket.create_connection(
                    ("127.0.0.1", int(origin.rsplit(":", 1)[1])), timeout=10
                ) as conn,
                ctx.wrap_socket(conn, server_hostname=DOMAIN) as tls_conn,
            ):
                print("Test handshake", tls_conn.cipher())
            ctx.minimum_version = ctx.maximum_version = ssl.TLSVersion.TLSv1_2
            with socket.create_connection(
                ("127.0.0.1", int(origin.rsplit(":", 1)[1])), timeout=10
            ) as conn:
                try:
                    ctx.wrap_socket(conn, server_hostname=DOMAIN).close()
                except ssl.SSLError as error:
                    assert "PROTOCOL_VERSION" in str(error), error
                else:
                    raise AssertionError("TLS 1.2 unexpectedly accepted")
        request("/.hidden", 403)
        request("/", 405, method="PUT")
        request("/login", accept="br, gzip")
        request("/static/dist/assets/missing.js", 404, "br, gzip")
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
        assert b'id="app"' not in request("/auth/login", accept="br, gzip")
        assert json.loads(request("/api/csrf", accept="br, gzip")) == {
            "header": "x-xsrf-token",
            "cookie": "XSRF-TOKEN",
        }
        subprocess.run(browser_command(origin), env=env, check=True)
        if production:
            verify_production_db()
            verify_schema_drift()
            ticket_query = (
                "SELECT id FROM public.ticket "
                "WHERE subject = 'Disposable Compose verification ticket'"
            )
            ticket = app_query(ticket_query)
            assert ticket.isdecimal(), "Browser ticket creation did not persist one row"
            compose(*DEPLOY, "migrate")
            compose("restart", "--timeout", "3", "web")
            compose("up", "-d", "--wait", "--wait-timeout", "150", "web")
            verify_production_db()
            assert app_query(ticket_query) == ticket
            print(
                "Production SQL and restricted app role passed drift and restart checks"
            )

            app_query((ROOT / "test/fixtures/inventory_scale.sql").read_text())
            subprocess.run(
                browser_command(origin),
                env=env | {"SIMPLETICKETS_SCALE_TEST": "1"},
                check=True,
            )

        # Exercise a genuine Vite rebuild without modifying the working checkout.
        context = work / "updated"
        context.mkdir()
        for name in (
            "Dockerfile",
            ".dockerignore",
            "config/nginx/nginx.prod.conf.template",
            "config/nginx/docker-entrypoint-tls.sh",
            "config/nginx/encoding.js",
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
