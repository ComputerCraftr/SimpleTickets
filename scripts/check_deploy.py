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

    def query(
        sql: str,
        *,
        app: bool = False,
        failure: str | None = None,
        database: str | None = None,
    ) -> str:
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
            database or env["POSTGRES_DB"],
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
        # PostgreSQL retains a dropped column slot even after the column disappears.
        assert (
            query(
                """select count(*) from pg_attribute
               where attrelid = '"user"'::regclass and (attisdropped or attname = 'role_id')"""
            )
            == "0"
        )
        # A second disposable database starts with the immutable version 1 schema.
        upgrade = "simpletickets_upgrade"
        query(f"CREATE DATABASE {upgrade}")
        query(
            "GRANT USAGE, CREATE ON SCHEMA public TO simpletickets_schema_owner",
            database=upgrade,
        )
        query("GRANT USAGE ON SCHEMA public TO simpletickets_app", database=upgrade)
        compose(
            "-f",
            "docker-compose.deploy.yml",
            "run",
            "--rm",
            "--no-deps",
            "-T",
            "-e",
            f"PGDATABASE={upgrade}",
            "--entrypoint",
            "psql",
            "migrate",
            "-X",
            "-w",
            "-1",
            "-v",
            "ON_ERROR_STOP=1",
            "-c",
            "SET ROLE simpletickets_schema_owner",
            "-f",
            "/release/sql/migrations/001_baseline.sql",
        )
        query(
            "INSERT INTO role(code,name) VALUES ('customer','Customer'),('agent','Agent')",
            app=True,
            database=upgrade,
        )
        query(
            "INSERT INTO \"user\"(ident,email,first_name,last_name,role_id) VALUES ('old','old@example.test','Old','User',1)",
            app=True,
            database=upgrade,
        )
        query(
            "INSERT INTO ticket(subject) VALUES ('history')", app=True, database=upgrade
        )
        query(
            "INSERT INTO ticket_thread(ticket_id,body,created_by_user_id) VALUES (1,'historic',1)",
            app=True,
            database=upgrade,
        )
        compose(*DEPLOY[:-1], "-e", f"PGDATABASE={upgrade}", "migrate")
        assert (
            query("SELECT user_id,role_id FROM membership", app=True, database=upgrade)
            == "1|1"
        )
        assert (
            query(
                "SELECT body,author_role FROM ticket_thread", app=True, database=upgrade
            )
            == "historic|1"
        )
        query(
            "INSERT INTO membership(user_id,role_id,granted_at,imported) VALUES (1,2,now(),false)",
            app=True,
            database=upgrade,
        )
        assert (
            query(
                "SELECT count(*) FROM membership WHERE user_id=1",
                app=True,
                database=upgrade,
            )
            == "2"
        )
        compose(*DEPLOY[:-1], "-e", f"PGDATABASE={upgrade}", "migrate")
        assert (
            query(
                "SELECT count(*) FROM membership WHERE user_id=1",
                app=True,
                database=upgrade,
            )
            == "2"
        )
        assert (
            query(
                "SELECT imported AND revoked_at IS NULL FROM membership WHERE user_id=1 AND role_id=1",
                app=True,
                database=upgrade,
            )
            == "t"
        )
        query(
            "INSERT INTO membership(user_id,role_id,granted_at,imported) VALUES (1,1,now(),false)",
            app=True,
            database=upgrade,
            failure="membership_nonoverlap",
        )
        query(
            "UPDATE membership SET revoked_at=now()+interval '1 second' WHERE user_id=1 AND role_id=1",
            app=True,
            database=upgrade,
        )
        query(
            "UPDATE membership SET revoked_at=now()+interval '2 seconds' WHERE user_id=1 AND role_id=1",
            app=True,
            database=upgrade,
            failure="membership history is immutable",
        )
        query(
            "DELETE FROM membership WHERE user_id=1 AND role_id=1",
            app=True,
            database=upgrade,
            failure="permission denied",
        )
        query(
            "INSERT INTO membership(user_id,role_id,granted_at,imported) VALUES (1,1,now()+interval '1 second',false)",
            app=True,
            database=upgrade,
        )
        query(
            "insert into ticket_thread(ticket_id,body,created_by_user_id,author_membership) select 1,'attributed',1,id from current_membership where user_id=1 and role_id=2",
            app=True,
            database=upgrade,
        )
        query(
            "update ticket_thread set author_membership=null where body='attributed'",
            app=True,
            database=upgrade,
            failure="ticket attribution is immutable",
        )
        query(
            "update ticket_thread set author_role=null where body='historic'",
            app=True,
            database=upgrade,
            failure="ticket attribution is immutable",
        )
        query(
            "insert into ticket_thread(ticket_id,body,created_by_user_id,author_membership) select 1,'invalid',null,id from current_membership where user_id=1 and role_id=2",
            app=True,
            database=upgrade,
            failure="membership does not authorize",
        )
        plan = query(
            "set enable_seqscan=off; explain select * from current_membership where user_id=1 and revoked_at is null",
            database=upgrade,
        )
        assert "membership_current_user_idx" in plan, plan
        # The legacy URL was discarded and no avatar was activated during upgrade.
        assert query("SELECT count(*) FROM avatar", app=True, database=upgrade) == "0"
        query(
            "INSERT INTO avatar(user_id,preset,updated_at) VALUES (1,'sun',now())",
            app=True,
            database=upgrade,
        )
        query(
            "UPDATE avatar SET preset='moon' WHERE user_id=1",
            app=True,
            database=upgrade,
        )
        query(
            "INSERT INTO avatar(user_id,updated_at) VALUES (1,now())",
            app=True,
            database=upgrade,
            failure="ERROR:",
        )
        for invalid in (
            "preset = null",
            "preset = 'missing'",
            "image = decode('00', 'hex')",
            "preset = null, image = ''::bytea",
            "preset = null, image = decode(repeat('00', 262145), 'hex')",
        ):
            query(
                f"update avatar set {invalid} where user_id=1",
                app=True,
                database=upgrade,
                failure="avatar_content_check",
            )
        query("DELETE FROM avatar WHERE user_id=1", app=True, database=upgrade)
        # A real version 3 installation must keep unknown historic provenance.
        v3 = "simpletickets_v3"
        query(f"CREATE DATABASE {v3}")
        query(
            "GRANT USAGE, CREATE ON SCHEMA public TO simpletickets_schema_owner",
            database=v3,
        )
        query("GRANT USAGE ON SCHEMA public TO simpletickets_app", database=v3)
        compose(
            "-f",
            "docker-compose.deploy.yml",
            "run",
            "--rm",
            "--no-deps",
            "-T",
            "-e",
            f"PGDATABASE={v3}",
            "--entrypoint",
            "psql",
            "migrate",
            "-X",
            "-w",
            "-1",
            "-v",
            "ON_ERROR_STOP=1",
            "-c",
            "SET ROLE simpletickets_schema_owner",
            "-f",
            "/release/sql/migrations/001_baseline.sql",
            "-v",
            "upgrade_legacy=true",
            "-f",
            "/release/sql/migrations/002_inventory.sql",
            "-v",
            "fresh_install=false",
            "-f",
            "/release/sql/migrations/003_avatar.sql",
        )
        query(
            "insert into role(code,name) values ('customer','Customer')",
            app=True,
            database=v3,
        )
        query(
            "insert into \"user\"(ident,email,first_name,last_name) values ('legacy','legacy@example.test','Legacy','User')",
            app=True,
            database=v3,
        )
        query(
            "insert into membership(user_id,role_id) values (1,1)",
            app=True,
            database=v3,
        )
        query("insert into ticket(subject) values ('legacy')", app=True, database=v3)
        query(
            "insert into ticket_thread(ticket_id,body,created_by_user_id,author_role,created_at) values (1,'legacy',1,1,'2021-01-01 UTC')",
            app=True,
            database=v3,
        )
        query("insert into company(name) values ('Legacy')", app=True, database=v3)
        query(
            "insert into site_location(company_id,code,name,is_active) values (1,'LEG','Legacy',true)",
            app=True,
            database=v3,
        )
        query(
            "insert into asset_category(company_id,name,life,residual) values (1,'Legacy',365,0)",
            app=True,
            database=v3,
        )
        query(
            "insert into asset(company_id,tag,name,group_ref,site,created) values (1,'LEG','Legacy',1,1,'2021-01-01 UTC')",
            app=True,
            database=v3,
        )
        query(
            "insert into asset_event(asset_id,actor,recorded,effective,kind,note,site) values (1,1,'2021-01-01 UTC','2021-01-01','register','legacy',1)",
            app=True,
            database=v3,
        )
        compose(*DEPLOY[:-1], "-e", f"PGDATABASE={v3}", "migrate")
        assert (
            query(
                "select author_role=1 and author_membership is null and created_at='2021-01-01 UTC'::timestamptz from ticket_thread",
                app=True,
                database=v3,
            )
            == "t"
        )
        assert (
            query(
                "select actor_membership is null and recorded='2021-01-01 UTC'::timestamptz from asset_event",
                app=True,
                database=v3,
            )
            == "t"
        )
        assert query("select imported from membership", app=True, database=v3) == "t"
        query(
            "update membership set revoked_at=clock_timestamp() where id=1",
            app=True,
            database=v3,
        )
        assert (
            query(
                "select count(*) from current_membership where user_id=1",
                app=True,
                database=v3,
            )
            == "0"
        )
        query(
            "update membership set role_id=2 where id=1",
            app=True,
            database=v3,
            failure="membership history is immutable",
        )
        query(
            "insert into membership(user_id,role_id,granted_at,revoked_at,imported) select 1,1,now()+n*interval '2 seconds',now()+(n*2+1)*interval '1 second',false from generate_series(1,1000) n",
            database=v3,
        )
        plan = query(
            "analyze membership; explain analyze select * from current_membership where user_id=1",
            database=v3,
        )
        assert "Execution Time" in plan
        # Test a populated version 2 upgrade with a legacy URL.
        v2 = "simpletickets_v2"
        query(f"CREATE DATABASE {v2}")
        query(
            "GRANT USAGE, CREATE ON SCHEMA public TO simpletickets_schema_owner",
            database=v2,
        )
        query("GRANT USAGE ON SCHEMA public TO simpletickets_app", database=v2)
        compose(
            "-f",
            "docker-compose.deploy.yml",
            "run",
            "--rm",
            "--no-deps",
            "-T",
            "-e",
            f"PGDATABASE={v2}",
            "--entrypoint",
            "psql",
            "migrate",
            "-X",
            "-w",
            "-1",
            "-v",
            "ON_ERROR_STOP=1",
            "-c",
            "SET ROLE simpletickets_schema_owner",
            "-f",
            "/release/sql/migrations/001_baseline.sql",
            "-v",
            "upgrade_legacy=true",
            "-f",
            "/release/sql/migrations/002_inventory.sql",
        )
        query(
            "INSERT INTO role(code,name) VALUES ('customer','Customer')",
            app=True,
            database=v2,
        )
        query(
            "INSERT INTO \"user\"(ident,email,first_name,last_name,avatar_url) VALUES ('v2','v2@example.test','Old','User','https://invalid.example/avatar')",
            app=True,
            database=v2,
        )
        compose(*DEPLOY[:-1], "-e", f"PGDATABASE={v2}", "migrate")
        assert query("SELECT count(*) FROM avatar", app=True, database=v2) == "0"
        assert (
            query(
                "SELECT count(*) FROM information_schema.columns WHERE table_name='user' AND column_name='avatar_url'",
                database=v2,
            )
            == "0"
        )
        compose(*DEPLOY[:-1], "-e", f"PGDATABASE={v2}", "migrate")
        query(
            "INSERT INTO avatar(user_id,preset,updated_at) VALUES (1,'leaf',now())",
            app=True,
            database=v2,
        )
        # Exercise the exact BYTEA limit and a binary round trip independently
        # of raster decoding. The inert fixture is never served to a browser.
        query(
            """insert into "user"(ident,email,first_name,last_name)
               values ('binary','binary@example.test','Binary','Test')""",
            app=True,
            database=v2,
        )
        query(
            """insert into avatar(user_id,image,updated_at)
               select id,decode(repeat('00ff',131072),'hex'),now()
               from "user" where ident='binary'""",
            app=True,
            database=v2,
        )
        backup = compose(
            "exec",
            "-T",
            "db",
            "pg_dump",
            "-U",
            env["POSTGRES_USER"],
            "--no-owner",
            "--no-privileges",
            v2,
        )
        restored = "simpletickets_restore"
        query(f"CREATE DATABASE {restored}")
        result = subprocess.run(
            [
                *base,
                "exec",
                "-T",
                "db",
                "psql",
                "-X",
                "-v",
                "ON_ERROR_STOP=1",
                "-U",
                env["POSTGRES_USER"],
                "-d",
                restored,
            ],
            input=backup,
            text=True,
            capture_output=True,
            cwd=ROOT,
            env=env,
            check=False,
            timeout=120,
        )
        assert result.returncode == 0, result.stderr
        assert (
            query("select preset from avatar where image is null", database=restored)
            == "leaf"
        )
        assert (
            query(
                "select image=decode(repeat('00ff',131072),'hex') from avatar where preset is null",
                database=restored,
            )
            == "t"
        )
        # Compare actual catalog definitions and application grants across paths.
        catalogs = (
            "SELECT table_name,column_name,data_type,is_nullable,column_default FROM information_schema.columns WHERE table_schema='public' ORDER BY 1,2",
            "SELECT conrelid::regclass,conname,pg_get_constraintdef(oid) FROM pg_constraint WHERE connamespace='public'::regnamespace ORDER BY 1,2",
            "select indexname,indexdef from pg_indexes where schemaname='public' order by 1",
            "select relname,has_sequence_privilege('simpletickets_app',oid,'usage') from pg_class where relkind='S' and relnamespace='public'::regnamespace order by 1",
            "SELECT table_name,privilege_type FROM information_schema.role_table_grants WHERE table_schema='public' AND grantee='simpletickets_app' ORDER BY 1,2",
        )
        for catalog in catalogs:
            assert (
                query(catalog)
                == query(catalog, database=upgrade)
                == query(catalog, database=v2)
            ), catalog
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
        assert (
            query("SELECT version FROM schema_migrations ORDER BY version", app=True)
            == "1\n2\n3\n4"
        )
        for statement in (
            "CREATE TABLE forbidden(id integer)",
            "CREATE TEMP TABLE forbidden(id integer)",
            "ALTER TABLE ticket ADD COLUMN forbidden integer",
            "UPDATE schema_migrations SET version=5 WHERE version=4",
            "ALTER TABLE schema_migrations ADD COLUMN forbidden integer",
            "DELETE FROM asset_event",
            "UPDATE asset_snapshot SET cost=0",
            "SET ROLE simpletickets_schema_owner",
            "SET ROLE simpletickets_deploy",
        ):
            query(statement, app=True, failure="ERROR:")
        query("UPDATE schema_migrations SET version=5 WHERE version=4")
        compose(
            *DEPLOY, "migrate", failure="Unexpected SimpleTickets migration version"
        )
        assert (
            query("SELECT version FROM schema_migrations ORDER BY version", app=True)
            == "1\n2\n3\n5"
        )
        print(
            "Explicit provisioning, migrations, rerun and restricted-role checks passed"
        )
    finally:
        compose("down", "--volumes", "--remove-orphans", "--timeout", "3")


if __name__ == "__main__":
    main()
