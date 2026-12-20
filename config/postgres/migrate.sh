#!/bin/sh
# Run once per release using the database bootstrap credentials, never from web.
set -eu

: "${PGUSER:?Set the database bootstrap user}"
: "${PGDATABASE:?Set the database name}"
: "${PGPASSWORD:?Set the database bootstrap password}"
: "${SIMPLETICKETS_APP_DB_PASSWORD:?Set a separate application database password}"
if [ "$PGPASSWORD" = "$SIMPLETICKETS_APP_DB_PASSWORD" ]; then
    echo 'Application and database bootstrap passwords must differ.' >&2
    exit 1
fi
case "$PGUSER" in
    simpletickets_app|simpletickets_schema_owner)
        echo 'The bootstrap user cannot be an application or schema-owner role.' >&2
        exit 1
        ;;
esac

cd "${SQL_MIGRATIONS_DIR:-/migration/sql}"
exec psql --no-psqlrc --no-password --single-transaction --set=ON_ERROR_STOP=1 --file=- <<'SQL'
\getenv app_password SIMPLETICKETS_APP_DB_PASSWORD
select pg_advisory_xact_lock(1973922301, 1);

-- Do not turn an existing unversioned deployment into a fresh installation.
do $$
begin
    if to_regclass('public.schema_migrations') is null and exists (
        select from pg_class where relnamespace = 'public'::regnamespace
    ) then
        raise exception 'Unversioned public schema; use an empty database for this release';
    end if;
    if to_regclass('public.schema_migrations') is not null then
        if (select array_agg(version order by version) from public.schema_migrations)
           is distinct from array[1] then
            raise exception 'Unexpected SimpleTickets migration version; expected version 1';
        end if;
    end if;
end
$$;

do $$
begin
    if not exists (select from pg_roles where rolname = 'simpletickets_schema_owner') then
        create role simpletickets_schema_owner nologin noinherit;
    end if;
    if not exists (select from pg_roles where rolname = 'simpletickets_app') then
        create role simpletickets_app login noinherit;
    end if;
    if exists (
        select from pg_roles r
        where r.rolname in ('simpletickets_schema_owner', 'simpletickets_app')
          and (r.rolsuper or r.rolcreaterole or r.rolcreatedb or r.rolreplication
               or r.rolbypassrls or r.rolinherit
               or r.rolcanlogin <> (r.rolname = 'simpletickets_app')
               or exists (select from pg_auth_members m where m.member = r.oid))
    ) then
        raise exception 'Unexpected privileges or role membership on a SimpleTickets role';
    end if;
end
$$;

alter role simpletickets_app password :'app_password';
\unset app_password
select format(
    'revoke create, temporary on database %I from public, simpletickets_app',
    current_database()
)
\gexec
revoke create on schema public from public, simpletickets_app;
grant usage, create on schema public to simpletickets_schema_owner;
grant usage on schema public to simpletickets_app;

select to_regclass('public.schema_migrations') is null as install_baseline \gset
\if :install_baseline
    set local role simpletickets_schema_owner;
    \i 001_baseline.sql
    reset role;
\endif
SQL
