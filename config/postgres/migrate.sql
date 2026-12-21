-- Executed in a single transaction by the deployment client.
set local role simpletickets_schema_owner;
set local search_path = public;
\ir guard.sql
\ir verify_roles.sql

select to_regclass('public.schema_migrations') is null as install_baseline \gset
\if :install_baseline
    \ir ../../sql/migrations/001_baseline.sql
\endif
