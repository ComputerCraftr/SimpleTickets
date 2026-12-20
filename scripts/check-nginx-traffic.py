"""Exercise development and production proxies with a disposable upstream."""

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
            "nginx:alpine",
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
            f"{assets}:/srv/www/static:ro",
            "--network",
            name,
            "-p",
            "127.0.0.1::8080",
            "nginx:alpine",
            "-g",
            "daemon off;",
        )
        docker("start", name + "-proxy")
        port = int(docker("port", name + "-proxy", "8080/tcp").rsplit(":", 1)[1])
        time.sleep(0.5)
        response = request(port, "/tickets")
        assert response.status == 200 and response.read().decode() == "SPA shell"
        assert request(port, "/static/dist/assets/missing.js").status == 404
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
        dh = Path(directory) / "certs"
        dh.mkdir()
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
        subprocess.run(
            [
                "openssl",
                "dhparam",
                "-dsaparam",
                "-out",
                str(dh / "dhparam.pem"),
                "2048",
            ],
            check=True,
            capture_output=True,
        )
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
            "nginx:alpine",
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
        (certs / "dhparam.pem").write_bytes((dh / "dhparam.pem").read_bytes())
        (certs / "dhparam.pem").chmod(0o644)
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
            f"{assets}:/srv/www/static:ro",
            "-v",
            f"{certs}:/etc/nginx/tls:ro",
            "-v",
            f"{pki}/proxy:/etc/nginx/proxy-tls:ro",
            "nginx:alpine",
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
        tls.close()
        assert b"200 OK" in result and b"SPA shell" in result
        assert b"Strict-Transport-Security" in result
        assert b"Alt-Svc: h3=" in result
        assert b"Set-Cookie:" not in result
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
