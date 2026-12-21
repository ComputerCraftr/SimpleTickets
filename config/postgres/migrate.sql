-- Executed in a single transaction by the deployment client.
set local role simpletickets_schema_owner;
set local search_path = public;
\ir guard.sql
\ir verify_roles.sql

select to_regclass('public.schema_migrations') is null as fresh_install \gset
\if :fresh_install
    -- The current baseline excludes the retired single-role column.
    \ir ../../sql/migrations/current_baseline.sql
\endif
select not :'fresh_install'::boolean as upgrade_legacy,
       not exists (select from schema_migrations where version = 2) as install_inventory \gset
\if :install_inventory
    \ir ../../sql/migrations/002_inventory.sql
\endif

select not exists (select from schema_migrations where version = 3) as install_avatar \gset
\if :install_avatar
    \ir ../../sql/migrations/003_avatar.sql
\endif

select not exists (select from schema_migrations where version = 4) as install_dated_membership \gset
\if :install_dated_membership
    \ir ../../sql/migrations/004_membership_history.sql
\endif
