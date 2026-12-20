"""Run backend tests only against an isolated disposable PostgreSQL cluster."""

import glob
import os
import secrets
import subprocess
import sys
from pathlib import Path

from disposable_db import database

network = "simpletickets-test-" + secrets.token_hex(8)
env = os.environ | {
    "YESOD_PGUSER": "simple_tickets",
    "YESOD_TEST_PGDATABASE": "simple_tickets_test",
    "YESOD_ADMIN_EMAIL": "admin@example.test",
    "YESOD_PGPASS": secrets.token_hex(24),
    "YESOD_ADMIN_PASSWORD": secrets.token_hex(24),
}


def main() -> None:
    image = sys.argv[1] if len(sys.argv) > 1 else "simpletickets-test"
    if len(sys.argv) > 2:
        raise SystemExit("Usage: check-backend.sh [image]")
    with database(env, network, env["YESOD_TEST_PGDATABASE"], internal=False) as db:
        inputs = [
            "app",
            "src",
            "test",
            "templates",
            "config/favicon.ico",
            "config/robots.txt",
            "package.yaml",
            "stack.yaml",
            "stack.yaml.lock",
            "static/.gitkeep",
            "sql",
        ]
        for pattern in (
            "config/*.yml",
            "config/*.yesodroutes",
            "config/*.persistentmodels",
        ):
            inputs.extend(glob.glob(pattern))
        with subprocess.Popen(
            ["tar", "-cf", "-", *inputs],
            stdout=subprocess.PIPE,
            env=env | {"COPYFILE_DISABLE": "1"},
        ) as tar:
            result = subprocess.run(
                [
                    "docker",
                    "run",
                    "--rm",
                    "-i",
                    "--network",
                    network,
                    "-w",
                    "/app",
                    "-e",
                    "YESOD_PGUSER",
                    "-e",
                    "YESOD_PGPASS",
                    "-e",
                    "YESOD_TEST_PGDATABASE",
                    "-e",
                    "YESOD_PGHOST=db",
                    "-e",
                    "YESOD_ADMIN_EMAIL",
                    "-e",
                    "YESOD_ADMIN_PASSWORD",
                    image,
                    "sh",
                    "-ec",
                    'test "$(id -u)" = 33 && tar xf - && stack --system-ghc --no-install-ghc test --fast',
                ],
                stdin=tar.stdout,
                env=env,
                check=False,
            )
            if tar.stdout is not None:
                tar.stdout.close()
            if tar.wait() or result.returncode:
                raise RuntimeError("Backend test or project input archive failed")
        with Path("sql/postgres_indexes.sql").open("rb") as source:
            subprocess.run(
                [
                    "docker",
                    "exec",
                    "-i",
                    db,
                    "psql",
                    "-v",
                    "ON_ERROR_STOP=1",
                    "-U",
                    env["YESOD_PGUSER"],
                    "-d",
                    env["YESOD_TEST_PGDATABASE"],
                ],
                stdin=source,
                env=env,
                check=True,
            )


if __name__ == "__main__":
    main()
