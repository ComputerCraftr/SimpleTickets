"""Verify runtime permissions and persistent session state in disposable containers."""

import os
import secrets
import sys
import time
from functools import partial

from disposable_db import database
from disposable_db import docker as run_docker

name = "simpletickets-runtime-" + secrets.token_hex(8)
env = os.environ | {
    "YESOD_PGPASS": secrets.token_hex(24),
    "YESOD_ADMIN_PASSWORD": secrets.token_hex(24),
}


docker = partial(run_docker, env)


def start_web(image: str) -> str:
    docker(
        "run",
        "-d",
        "--name",
        name,
        "--network",
        name,
        "--read-only",
        "--cap-drop",
        "ALL",
        "--security-opt",
        "no-new-privileges",
        "--tmpfs",
        "/tmp:rw,noexec,nosuid,nodev,size=32m,mode=1777",
        "-v",
        f"{name}-key:/var/lib/simpletickets",
        "-e",
        "YESOD_PGHOST=db",
        "-e",
        "YESOD_PGPASS",
        "-e",
        "YESOD_ADMIN_EMAIL=admin@example.test",
        "-e",
        "YESOD_ADMIN_PASSWORD",
        image,
        capture=True,
    )
    for _ in range(60):
        if (
            docker(
                "exec",
                name,
                "curl",
                "-fsS",
                "http://127.0.0.1:3000/api/health",
                capture=True,
                check=False,
            ).returncode
            == 0
        ):
            return docker(
                "exec",
                name,
                "sh",
                "-ec",
                """
test "$(stat -c %u:%g:%a "$YESOD_SESSION_KEY_FILE")" = 33:33:600
grep -Eq "^CapEff:[[:space:]]+0+$" /proc/1/status
grep -Eq "^NoNewPrivs:[[:space:]]+1$" /proc/1/status
curl -fsS http://127.0.0.1:3000/api/csrf | grep -q 'x-xsrf-token'
test "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/login)" = 404
sha256sum "$YESOD_SESSION_KEY_FILE"
""",
                capture=True,
            ).stdout
        if (
            docker(
                "inspect", "-f", "{{.State.Running}}", name, capture=True
            ).stdout.strip()
            != "true"
        ):
            break
        time.sleep(1)
    raise RuntimeError("Web container failed to become healthy")


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("Pass a built web image")
    image = sys.argv[1]
    docker(
        "run",
        "--rm",
        "--network",
        "none",
        "--entrypoint",
        "sh",
        image,
        "-ec",
        """
test "$(id -un)" = www-data
test "$(id -g)" = 33
test "$(stat -c %u:%g:%a /app/bin/simple-tickets)" = 0:33:550
test ! -e /app/static
test ! -e /app/src
test ! -e /app/config
test ! -e /app/.env
test ! -r /etc/shadow
test -z "$(find /app -writable -print -quit)"
test "$(stat -c %u:%g:%a /var/lib/simpletickets)" = 33:33:700
test -w /var/lib/simpletickets
""",
    )
    with database(env, name, "simple_tickets", internal=True):
        docker("volume", "create", f"{name}-key", capture=True)
        try:
            initial = start_web(image)
            docker("rm", "-f", name, capture=True)
            replacement = start_web(image)
            if not initial or initial != replacement:
                raise RuntimeError("Session key changed across container replacement")
            print(
                "Verified www-data, immutable application files, restricted capabilities and persistent session key"
            )
        except Exception:
            docker("logs", "--tail", "12", name, check=False)
            raise
        finally:
            docker("rm", "-fv", name, capture=True, check=False)
            docker("volume", "rm", f"{name}-key", capture=True)


if __name__ == "__main__":
    main()
