"""Helpers for Docker-backed tests with uniquely named resources."""

import subprocess
import time
from collections.abc import Iterator
from contextlib import contextmanager


def docker(
    env: dict[str, str], *args: str, capture: bool = False, check: bool = True
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["docker", *args], env=env, text=True, capture_output=capture, check=check
    )


def wait_database(env: dict[str, str], name: str, user: str, database: str) -> None:
    for _ in range(60):
        if (
            docker(
                env,
                "exec",
                name,
                "pg_isready",
                "-h",
                "127.0.0.1",
                "-U",
                user,
                "-d",
                database,
                capture=True,
                check=False,
            ).returncode
            == 0
        ):
            return
        time.sleep(1)
    raise RuntimeError("Database failed to become ready")


@contextmanager
def database(
    env: dict[str, str], network: str, db_name: str, *, internal: bool
) -> Iterator[str]:
    """Use a unique network so the test runner can only resolve its own db alias."""
    name = network + "-db"
    user = "simple_tickets"
    options = ["--internal"] if internal else []
    docker(env, "network", "create", *options, network, capture=True)
    try:
        docker(
            env | {"POSTGRES_PASSWORD": env["YESOD_PGPASS"]},
            "run",
            "-d",
            "--name",
            name,
            "--network",
            network,
            "--network-alias",
            "db",
            "-e",
            f"POSTGRES_DB={db_name}",
            "-e",
            f"POSTGRES_USER={user}",
            "-e",
            "POSTGRES_PASSWORD",
            "postgres:19-alpine",
            capture=True,
        )
        try:
            wait_database(env, name, user, db_name)
            yield name
        finally:
            docker(env, "rm", "-fv", name, capture=True)
    finally:
        docker(env, "network", "rm", network, capture=True)
