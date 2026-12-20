"""Exercise development and production proxies with a disposable upstream."""

import json
import os
import socket
import ssl
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
import uuid
from http.client import HTTPResponse
from pathlib import Path
from typing import cast

from nginx_image import NGINX_IMAGE

root = Path(__file__).resolve().parent.parent
name = "simpletickets-check-" + uuid.uuid4().hex[:10]


def docker(*args: str) -> str:
    return subprocess.run(
        ["docker", *args], check=True, text=True, capture_output=True
    ).stdout.strip()


def request(
    port: int, path: str, headers: dict[str, str] | None = None
) -> HTTPResponse | urllib.error.HTTPError:
    req = urllib.request.Request(
        f"http://127.0.0.1:{port}{path}", headers=headers or {}
    )
    try:
        return cast(HTTPResponse, urllib.request.urlopen(req, timeout=3))
    except urllib.error.HTTPError as error:
        return error


def connect(port: int) -> socket.socket:
    for attempt in range(50):
        try:
            return socket.create_connection(("127.0.0.1", port), timeout=3)
        except ConnectionRefusedError:
            if attempt == 49:
                raise
            time.sleep(0.1)

    raise TimeoutError("Proxy did not accept connections")


with tempfile.TemporaryDirectory(dir=root) as directory:
    Path(directory).chmod(0o755)
    assets = Path(directory) / "assets"
    (assets / "dist/assets").mkdir(parents=True)
    (assets / "dist/index.html").write_text("SPA shell")
    (assets / "dist/assets/test.js").write_text("console.log(1)")
    config = Path(directory) / "stub.conf"
    config.write_text(
        "events {} http { server { listen 3000; "
        'add_header Set-Cookie "csrf=test; Path=/"; '
        'return 200 "$request_uri|$http_x_csrf_token|$http_x_forwarded_for"; '
        "} }"
    )
    try:
        docker("network", "create", name)
        docker(
            "create",
            "--name",
            name + "-web",
            "--network",
            name,
            "--network-alias",
            "web",
            "-p",
            "127.0.0.1::3443",
            NGINX_IMAGE,
        )
        docker("cp", str(config), name + "-web:/etc/nginx/nginx.conf")
        docker("start", name + "-web")
        docker(
            "create",
            "--name",
            name + "-proxy",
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
            "-v",
            f"{root}/config/nginx/nginx.conf:/etc/nginx/nginx.conf:ro",
            "-v",
            f"{root}/config/nginx/encoding.js:/etc/nginx/encoding.js:ro",
            "-v",
            f"{assets}:/srv/www/static:ro",
            "--network",
            name,
            "-p",
            "127.0.0.1::8080",
            NGINX_IMAGE,
            "-g",
            "daemon off;",
        )
        docker("start", name + "-proxy")
        port = int(docker("port", name + "-proxy", "8080/tcp").rsplit(":", 1)[1])
        time.sleep(0.5)
        with connect(port) as unknown:
            unknown.sendall(
                b"GET / HTTP/1.1\r\nHost: unknown.example.test\r\nConnection: close\r\n\r\n"
            )
            assert unknown.recv(1) == b""
        response = request(port, "/tickets")
        assert response.status == 200 and response.read().decode() == "SPA shell"
        for key in (
            "X-Content-Type-Options",
            "Content-Security-Policy",
            "Referrer-Policy",
        ):
            assert key in response.headers
        for path, expected in (
            ("/static/dist/assets/test.js", 200),
            ("/static/dist/assets/missing.js", 404),
            ("/unknown", 404),
        ):
            asset_response = request(port, path)
            assert asset_response.status == expected
            for key in (
                "X-Content-Type-Options",
                "Content-Security-Policy",
                "Referrer-Policy",
            ):
                assert key in asset_response.headers
            if expected == 404:
                assert "immutable" not in asset_response.headers.get(
                    "Cache-Control", ""
                )
        assert request(port, "/api/csrf").status == 200
        response = request(
            port, "/api/tickets", {"X-CSRF-Token": "test", "X-Forwarded-For": "spoofed"}
        )
        forwarded = response.read().decode()
        assert "|test|" in forwarded and "spoofed" not in forwarded
        forbidden = request(port, "/.env")
        assert forbidden.status == 403 and b"nginx" not in forbidden.read().lower()
        assert request(port, "/api/auth/.env").status == 403
        put = urllib.request.Request(
            f"http://127.0.0.1:{port}/api/tickets", method="PUT"
        )
        try:
            urllib.request.urlopen(put, timeout=3)
            raise AssertionError("PUT unexpectedly accepted")
        except urllib.error.HTTPError as error:
            assert error.code == 405
        statuses = [request(port, "/api/auth/me").status for _ in range(30)]
        assert 200 in statuses and 503 in statuses, statuses
        print(
            "Development proxy routes, CSRF forwarding, hidden paths, and rate limit passed"
        )

        certs = Path(directory) / "letsencrypt/live/example.org"
        certs.mkdir(parents=True)
        subprocess.run(
            [
                "openssl",
                "req",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-keyout",
                str(certs / "privkey.pem"),
                "-out",
                str(certs / "fullchain.pem"),
                "-days",
                "1",
                "-subj",
                "/CN=example.org",
                "-addext",
                "subjectAltName=DNS:example.org",
            ],
            check=True,
            capture_output=True,
        )
        (certs / "chain.pem").write_bytes((certs / "fullchain.pem").read_bytes())
        pki = Path(directory) / "upstream"
        subprocess.run(
            [str(root / "scripts/init-upstream-pki.sh")],
            env={**os.environ, "UPSTREAM_PKI_DIR": str(pki)},
            check=True,
            capture_output=True,
        )
        pki.chmod(0o755)
        (pki / "proxy").chmod(0o755)
        (pki / "sidecar").chmod(0o755)
        for fixture in list((pki / "proxy").iterdir()) + list(
            (pki / "sidecar").iterdir()
        ):
            fixture.chmod(0o644)
        docker(
            "create",
            "--name",
            name + "-sidecar",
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
            "--network",
            "container:" + name + "-web",
            "-v",
            f"{root}/config/nginx/upstream.conf:/etc/nginx/nginx.conf:ro",
            "-v",
            f"{pki}/sidecar:/etc/nginx/upstream-tls:ro",
            NGINX_IMAGE,
            "-g",
            "daemon off;",
        )
        docker("start", name + "-sidecar")
        prod = Path(directory) / "nginx.conf"
        prod.write_text(
            (root / "config/nginx/nginx.prod.conf.template")
            .read_text()
            .replace("${DOMAIN_NAME}", "example.org")
            .replace("${ADMIN_NETWORK}", "192.0.2.0/24")
        )
        certs.chmod(0o755)
        for fixture in certs.iterdir():
            fixture.chmod(0o644)
        prod.chmod(0o644)
        docker(
            "create",
            "--name",
            name + "-prod",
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
            "--network",
            name,
            "-p",
            "127.0.0.1::8443",
            "-v",
            f"{prod}:/etc/nginx/nginx.conf:ro",
            "-v",
            f"{root}/config/nginx/encoding.js:/etc/nginx/encoding.js:ro",
            "-v",
            f"{assets}:/srv/www/static:ro",
            "-v",
            f"{certs}:/etc/nginx/tls:ro",
            "-v",
            f"{pki}/proxy:/etc/nginx/proxy-tls:ro",
            NGINX_IMAGE,
            "-g",
            "daemon off;",
        )
        docker("start", name + "-prod")
        prod_port = int(docker("port", name + "-prod", "8443/tcp").rsplit(":", 1)[1])
        time.sleep(0.5)
        context = ssl.create_default_context(cafile=str(certs / "fullchain.pem"))
        # Supplying SNI is required for the production default-server rejection.

        raw = connect(prod_port)
        tls = context.wrap_socket(raw, server_hostname="example.org")
        tls.sendall(
            b"GET /tickets HTTP/1.1\r\nHost: example.org\r\nConnection: close\r\n\r\n"
        )
        result = b""
        while True:
            chunk = tls.recv(4096)
            if not chunk:
                break
            result += chunk
        session = tls.session
        assert tls.version() == "TLSv1.3" and session and session.has_ticket
        tls.close()
        with (
            connect(prod_port) as raw,
            context.wrap_socket(
                raw, server_hostname="example.org", session=session
            ) as resumed,
        ):
            assert resumed.session_reused
        with connect(prod_port) as raw:
            try:
                context.wrap_socket(raw, server_hostname="unknown.example.test").close()
            except ssl.SSLError as error:
                assert "UNRECOGNIZED_NAME" in str(error), error
            else:
                raise AssertionError("Unknown SNI accepted")
        assert b"200 OK" in result and b"SPA shell" in result
        assert b"Strict-Transport-Security" in result
        assert b"Alt-Svc: h3=" in result
        assert b"Set-Cookie:" not in result
        for path in (
            "/static/dist/assets/test.js",
            "/static/dist/assets/missing.js",
            "/unknown",
        ):
            with (
                connect(prod_port) as raw,
                context.wrap_socket(raw, server_hostname="example.org") as tls,
            ):
                tls.sendall(
                    f"GET {path} HTTP/1.1\r\nHost: example.org\r\nConnection: close\r\n\r\n".encode()
                )
                result = tls.makefile("rb").read()
            for header in (
                b"Strict-Transport-Security:",
                b"X-Content-Type-Options:",
                b"Content-Security-Policy:",
                b"Referrer-Policy:",
            ):
                assert header in result
            assert (
                b"200 OK" if path.endswith("test.js") else b"404 Not Found"
            ) in result
            if not path.endswith("test.js"):
                assert b"immutable" not in result.lower()
        with (
            connect(prod_port) as raw,
            context.wrap_socket(raw, server_hostname="example.org") as tls,
        ):
            tls.sendall(
                b"GET /api/csrf HTTP/1.1\r\nHost: example.org\r\nConnection: close\r\n\r\n"
            )
            result = tls.makefile("rb").read()
        assert b"/api/csrf|" in result
        assert b"secure" in result.lower() and b"samesite=lax" in result.lower()
        print("Production TLS routing and HSTS passed with a test certificate")

        # A forged forwarding header cannot grant access to the admin network.
        with (
            connect(prod_port) as raw,
            context.wrap_socket(raw, server_hostname="example.org") as tls,
        ):
            tls.sendall(
                b"GET /api/admin/users HTTP/1.1\r\nHost: example.org\r\nX-Forwarded-For: 192.0.2.5\r\nConnection: close\r\n\r\n"
            )
            assert b"403 Forbidden" in tls.recv(4096)

        # A client that omits its certificate must not reach the application.
        attempt = subprocess.run(
            [
                "openssl",
                "s_client",
                "-quiet",
                "-connect",
                "127.0.0.1:"
                + docker("port", name + "-web", "3443/tcp").rsplit(":", 1)[1],
                "-servername",
                "backend.internal",
                "-CAfile",
                str(pki / "proxy/ca.crt"),
            ],
            input="GET /tickets HTTP/1.1\r\nHost: backend.internal\r\nConnection: close\r\n\r\n",
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
        assert "/tickets|" not in attempt.stdout
        assert (
            "400 Bad Request" in attempt.stdout
            or "certificate required" in attempt.stderr.lower()
        )

        for suffix in ("-proxy", "-prod", "-sidecar"):
            records = [
                json.loads(line)
                for line in docker("logs", name + suffix).splitlines()
                if line.startswith("{")
            ]
            assert any(
                row["status"] == 200
                and "/api/csrf" in row["request"]
                and row["time"]
                and row["address"]
                for row in records
            ), suffix
        print("Unknown hosts rejected, session resumed and JSON access logs verified")

        # A proxy with the wrong CA must reject the upstream server certificate.
        (pki / "proxy/ca.crt").write_bytes((certs / "fullchain.pem").read_bytes())
        docker("restart", name + "-prod")
        prod_port = int(docker("port", name + "-prod", "8443/tcp").rsplit(":", 1)[1])
        time.sleep(0.5)
        raw = connect(prod_port)
        tls = context.wrap_socket(raw, server_hostname="example.org")
        tls.sendall(
            b"GET /api/tickets HTTP/1.1\r\nHost: example.org\r\nConnection: close\r\n\r\n"
        )
        response_bytes = b""
        while True:
            chunk = tls.recv(4096)
            if not chunk:
                break
            response_bytes += chunk
        tls.close()
        assert (
            b"502 Bad Gateway" in response_bytes
            and b"/api/tickets|" not in response_bytes
        )
        print("Upstream mTLS rejects missing client identity and untrusted server")
    except Exception:
        subprocess.run(["docker", "logs", name + "-prod"], check=False)
        raise
    finally:
        for container in (
            name + "-prod",
            name + "-sidecar",
            name + "-proxy",
            name + "-web",
        ):
            subprocess.run(
                ["docker", "rm", "-f", container], capture_output=True, check=False
            )
        subprocess.run(
            ["docker", "network", "rm", name], capture_output=True, check=False
        )
