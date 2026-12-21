create table "membership"("id" serial8  primary key unique,"user_id" int8 not null,"role_id" int8 not null);
alter table "membership" add constraint "unique_membership" unique("user_id","role_id");
alter table "membership" add constraint "membership_user_id_fkey" foreign key("user_id") references "user"("id") on delete restrict  on update restrict;
alter table "membership" add constraint "membership_role_id_fkey" foreign key("role_id") references "role"("id") on delete restrict  on update restrict;
create table "inventory_scope"("id" serial8  primary key unique,"role_id" int8 not null,"scope" varchar not null);
alter table "inventory_scope" add constraint "unique_scope" unique("role_id");
alter table "inventory_scope" add constraint "inventory_scope_role_id_fkey" foreign key("role_id") references "role"("id") on delete restrict  on update restrict;
create table "inventory_currency"("id" serial8  primary key unique,"company_id" int8 not null,"code" varchar not null);
alter table "inventory_currency" add constraint "unique_currency" unique("company_id");
alter table "inventory_currency" add constraint "inventory_currency_company_id_fkey" foreign key("company_id") references "company"("id") on delete restrict  on update restrict;
create table "asset_category"("id" serial8  primary key unique,"company_id" int8 not null,"name" varchar not null,"life" int8 not null,"residual" int8 not null);
alter table "asset_category" add constraint "unique_category" unique("company_id","name");
alter table "asset_category" add constraint "asset_category_company_id_fkey" foreign key("company_id") references "company"("id") on delete restrict  on update restrict;
create table "asset"("id" serial8  primary key unique,"company_id" int8 not null,"tag" varchar not null,"name" varchar not null,"group_ref" int8 not null,"site" int8 not null,"holder" int8 null,"created" timestamp with time zone not null);
alter table "asset" add constraint "unique_asset_tag" unique("company_id","tag");
alter table "asset" add constraint "asset_company_id_fkey" foreign key("company_id") references "company"("id") on delete restrict  on update restrict;
alter table "asset" add constraint "asset_group_ref_fkey" foreign key("group_ref") references "asset_category"("id") on delete restrict  on update restrict;
alter table "asset" add constraint "asset_site_fkey" foreign key("site") references "site_location"("id") on delete restrict  on update restrict;
alter table "asset" add constraint "asset_holder_fkey" foreign key("holder") references "user"("id") on delete restrict  on update restrict;
create table "asset_event"("id" serial8  primary key unique,"asset_id" int8 not null,"actor" int8 not null,"recorded" timestamp with time zone not null,"effective" date not null,"kind" varchar not null,"note" varchar not null,"site" int8 not null,"holder" int8 null,"amount" int8 null,"life" int8 null,"residual" int8 null,"currency" varchar null);
alter table "asset_event" add constraint "asset_event_asset_id_fkey" foreign key("asset_id") references "asset"("id") on delete restrict  on update restrict;
alter table "asset_event" add constraint "asset_event_actor_fkey" foreign key("actor") references "user"("id") on delete restrict  on update restrict;
alter table "asset_event" add constraint "asset_event_site_fkey" foreign key("site") references "site_location"("id") on delete restrict  on update restrict;
alter table "asset_event" add constraint "asset_event_holder_fkey" foreign key("holder") references "user"("id") on delete restrict  on update restrict;
create table "asset_transfer"("id" serial8  primary key unique,"asset_id" int8 not null,"destination" int8 not null,"holder" int8 null);
alter table "asset_transfer" add constraint "unique_transfer" unique("asset_id");
alter table "asset_transfer" add constraint "asset_transfer_asset_id_fkey" foreign key("asset_id") references "asset"("id") on delete restrict  on update restrict;
alter table "asset_transfer" add constraint "asset_transfer_destination_fkey" foreign key("destination") references "site_location"("id") on delete restrict  on update restrict;
alter table "asset_transfer" add constraint "asset_transfer_holder_fkey" foreign key("holder") references "user"("id") on delete restrict  on update restrict;
create table "asset_snapshot"("id" serial8  primary key unique,"asset_id" int8 not null,"cutoff" date not null,"currency" varchar null,"cost" int8 null,"depreciation" int8 not null,"adjustments" int8 not null,
    "exact_charge" varchar null, "service" date null, "expires" date null, "residual" int8 null);
alter table "asset_snapshot" add constraint "unique_snapshot" unique("asset_id","cutoff");
alter table "asset_snapshot" add constraint "asset_snapshot_asset_id_fkey" foreign key("asset_id") references "asset"("id") on delete restrict  on update restrict;


-- Retain the capacity recorded at upgrade for historical ticket messages.
alter table ticket_thread add column author_role int8 references role(id);
\if :upgrade_legacy
update ticket_thread t set author_role = u.role_id from "user" u where t.created_by_user_id = u.id;
insert into membership(user_id,role_id) select id,role_id from "user";
do $$
begin
    if exists (select id,role_id from "user" except select user_id,role_id from membership) then
        raise exception 'Account role backfill incomplete';
    end if;
end
$$;
do $$
begin
    if exists (select from ticket_thread t join "user" u on t.created_by_user_id = u.id
               where t.author_role is distinct from u.role_id) then
        raise exception 'Ticket author role backfill incomplete';
    end if;
end
$$;
alter table "user" drop column role_id;
\endif
create index asset_history on asset_event(asset_id, effective, id);
create index asset_lookup on asset(tag);
grant select, insert, update, delete on membership, inventory_scope, asset_category, asset, asset_transfer to simpletickets_app;
grant select, insert on inventory_currency, asset_event, asset_snapshot to simpletickets_app;
grant usage on sequence membership_id_seq, inventory_scope_id_seq, inventory_currency_id_seq, asset_category_id_seq, asset_id_seq, asset_event_id_seq, asset_transfer_id_seq, asset_snapshot_id_seq to simpletickets_app;
insert into schema_migrations(version) values (2);
