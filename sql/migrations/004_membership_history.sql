-- Existing memberships have unknown prior provenance.
alter table membership drop constraint unique_membership;
alter table membership add column granted_at timestamptz not null default transaction_timestamp();
alter table membership add column revoked_at timestamptz;
alter table membership add column imported boolean not null default true;
alter table membership alter column granted_at drop default;
alter table membership alter column imported drop default;
alter table ticket_thread add column author_membership int8 references membership(id);
alter table asset_event add column actor_membership int8 references membership(id);
\ir ../membership_rules.sql
grant select on current_membership to simpletickets_app;
revoke delete, truncate on membership from simpletickets_app;
insert into schema_migrations(version) values (4);
