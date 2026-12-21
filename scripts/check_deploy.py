"""Exercise the release SQL clients on an isolated production Compose database."""

import os
import secrets
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEPLOY = ["-f", "docker-compose.deploy.yml", "run", "--rm", "--no-deps", "-T"]


def compose_environment() -> dict[str, str]:
    env = os.environ | {
        "DOMAIN_NAME": "tickets.example.test",
        "ADMIN_NETWORK": "192.0.2.0/24",
        "YESOD_ADMIN_EMAIL": "admin@example.test",
        "YESOD_ADMIN_PASSWORD": secrets.token_hex(24),
        "POSTGRES_USER": "simple_tickets",
        "POSTGRES_DB": "simple_tickets",
        "POSTGRES_PASSWORD": secrets.token_hex(24),
        "SIMPLETICKETS_APP_DB_PASSWORD": secrets.token_hex(24),
        "SIMPLETICKETS_DEPLOY_DB_PASSWORD": secrets.token_hex(24),
    }
    env["PGPASSWORD"] = env["SIMPLETICKETS_APP_DB_PASSWORD"]
    return env


def main() -> None:
    project = "st-deploy-" + secrets.token_hex(8)
    env = compose_environment()
    base = [
        "docker",
        "compose",
        "--env-file",
        os.devnull,
        "-p",
        project,
        "-f",
        "docker-compose.prod.yml",
    ]

    def compose(*args: str, failure: str | None = None) -> str:
        result = subprocess.run(
            [*base, *args],
            env=env,
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
            timeout=120,
        )
        if failure:
            assert result.returncode and failure in result.stderr, result.stderr
        elif result.returncode:
            raise RuntimeError(result.stderr)
        return result.stdout.strip()

    def query(sql: str, *, app: bool = False, failure: str | None = None) -> str:
        role = "simpletickets_app" if app else env["POSTGRES_USER"]
        host = ["-h", "127.0.0.1"] if app else []
        return compose(
            "exec",
            "-T",
            "-e",
            "PGPASSWORD",
            "db",
            "psql",
            "-XAtw",
            "-v",
            "ON_ERROR_STOP=1",
            *host,
            "-U",
            role,
            "-d",
            env["POSTGRES_DB"],
            "-c",
            sql,
            failure=failure,
        )

    services = compose("config", "--services").splitlines()
    assert not {"migrate", "provision"}.intersection(services)
    try:
        compose("up", "-d", "--wait", "db")
        compose(*DEPLOY, "provision")
        assert (
            query("SELECT to_regclass('public.schema_migrations') IS NULL", app=True)
            == "t"
        )
        query("GRANT pg_read_all_data TO simpletickets_deploy")
        for client in ("provision", "migrate"):
            compose(*DEPLOY, client, failure="Unexpected privileges or role membership")
        query("REVOKE pg_read_all_data FROM simpletickets_deploy")
        for create, drop in (
            ("CREATE TABLE legacy(id integer)", "DROP TABLE legacy"),
            ("CREATE SCHEMA legacy", "DROP SCHEMA legacy"),
            ("CREATE TYPE legacy AS ENUM ('old')", "DROP TYPE legacy"),
        ):
            query(create)
            compose(*DEPLOY, "migrate", failure="Unversioned database")
            assert (
                query("SELECT to_regclass('public.schema_migrations') IS NULL") == "t"
            )
            query(drop)
        compose(*DEPLOY, "migrate")
        query("INSERT INTO ticket_source(name) VALUES ('release sentinel')", app=True)
        password_query = (
            "SELECT rolpassword FROM pg_authid WHERE rolname='simpletickets_app'"
        )
        original = query(password_query)
        compose(*DEPLOY, "migrate")
        assert original and query(password_query) == original
        assert (
            query(
                "SELECT count(*) FROM ticket_source WHERE name='release sentinel'",
                app=True,
            )
            == "1"
        )
        assert query("SELECT version FROM schema_migrations", app=True) == "1"
        for statement in (
            "CREATE TABLE forbidden(id integer)",
            "CREATE TEMP TABLE forbidden(id integer)",
            "ALTER TABLE ticket ADD COLUMN forbidden integer",
            "UPDATE schema_migrations SET version=2",
            "ALTER TABLE schema_migrations ADD COLUMN forbidden integer",
            "SET ROLE simpletickets_schema_owner",
            "SET ROLE simpletickets_deploy",
        ):
            query(statement, app=True, failure="ERROR:")
        query("UPDATE schema_migrations SET version=2")
        compose(
            *DEPLOY, "migrate", failure="Unexpected SimpleTickets migration version"
        )
        assert query("SELECT version FROM schema_migrations", app=True) == "2"
        print(
            "Explicit provisioning, migrations, rerun and restricted-role checks passed"
        )
    finally:
        compose("down", "--volumes", "--remove-orphans", "--timeout", "3")


if __name__ == "__main__":
    main()
