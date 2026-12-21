\ir guard.sql
do $$
begin
    if not exists (select from pg_roles where rolname = 'simpletickets_schema_owner') then
        create role simpletickets_schema_owner nologin noinherit;
    end if;
    if not exists (select from pg_roles where rolname = 'simpletickets_app') then
        create role simpletickets_app login noinherit;
    end if;
    if not exists (select from pg_roles where rolname = 'simpletickets_deploy') then
        create role simpletickets_deploy login noinherit;
    end if;
end
$$;
grant simpletickets_schema_owner to simpletickets_deploy with inherit false, set true;
\ir verify_roles.sql

\getenv app_password SIMPLETICKETS_APP_DB_PASSWORD
\getenv deploy_password SIMPLETICKETS_DEPLOY_DB_PASSWORD
alter role simpletickets_app password :'app_password';
\unset app_password
alter role simpletickets_deploy password :'deploy_password';
\unset deploy_password
select format(
    'revoke create, temporary on database %I from public, simpletickets_app',
    current_database()
)
\gexec
revoke create on schema public from public, simpletickets_app;
grant usage, create on schema public to simpletickets_schema_owner;
grant usage on schema public to simpletickets_app;
