do $$
begin
    if not exists (select from pg_constraint where conrelid = 'membership'::regclass and conname = 'membership_interval_check') then
        alter table membership add constraint membership_interval_check check (revoked_at is null or revoked_at > granted_at);
    end if;
    if not exists (select from pg_constraint where conrelid = 'membership'::regclass and conname = 'membership_nonoverlap') then
        alter table membership add constraint membership_nonoverlap exclude using gist
          (int8range(user_id,user_id,'[]') with &&, int8range(role_id,role_id,'[]') with &&, tstzrange(granted_at,revoked_at,'[)') with &&);
    end if;
end
$$;
-- next statement
create index if not exists membership_current_user_idx on membership(user_id,role_id) where revoked_at is null;
-- next statement
create or replace view current_membership as
  select * from membership where granted_at <= statement_timestamp() and (revoked_at is null or revoked_at > statement_timestamp());
-- next statement
create or replace function protect_membership_history() returns trigger language plpgsql as $$
begin
    if tg_op = 'DELETE' or old.revoked_at is not null or
       new.user_id <> old.user_id or new.role_id <> old.role_id or
       new.granted_at <> old.granted_at or new.imported <> old.imported or
       new.revoked_at is null then
        raise exception 'membership history is immutable';
    end if;
    return new;
end
$$;
-- next statement
do $$
begin
    if not exists (select from pg_trigger where tgrelid = 'membership'::regclass and tgname = 'membership_history_guard') then
        create trigger membership_history_guard before update or delete on membership
          for each row execute function protect_membership_history();
    end if;
end
$$;

-- next statement
create or replace function protect_action_attribution() returns trigger language plpgsql as $$
declare
    selected membership%rowtype;
    actor_id bigint;
    evidence bigint;
    occurred timestamptz;
begin
    if tg_table_name = 'ticket_thread' then
        if tg_op = 'UPDATE' and (new.author_membership is distinct from old.author_membership or new.author_role is distinct from old.author_role or new.created_by_user_id is distinct from old.created_by_user_id or new.created_at is distinct from old.created_at) then
            raise exception 'ticket attribution is immutable';
        end if;
        if new.author_membership is not null and new.author_role is not null then
            raise exception 'ticket attribution must use a single source';
        end if;
        actor_id := new.created_by_user_id;
        evidence := new.author_membership;
        occurred := new.created_at;
    else
        if tg_op = 'UPDATE' and (new.actor_membership is distinct from old.actor_membership or new.actor is distinct from old.actor or new.recorded is distinct from old.recorded) then
            raise exception 'asset attribution is immutable';
        end if;
        actor_id := new.actor;
        evidence := new.actor_membership;
        occurred := new.recorded;
    end if;
    if evidence is not null and tg_op = 'INSERT' then
        select * into selected from membership where id=evidence for share;
        if not found or selected.user_id is distinct from actor_id or occurred < selected.granted_at or (selected.revoked_at is not null and occurred >= selected.revoked_at) then
            raise exception 'membership does not authorize the action at its recorded time';
        end if;
    end if;
    return new;
end
$$;
-- next statement
do $$
begin
    if not exists (select from pg_trigger where tgrelid='ticket_thread'::regclass and tgname='ticket_attribution_guard') then
        create trigger ticket_attribution_guard before insert or update on ticket_thread for each row execute function protect_action_attribution();
    end if;
    if not exists (select from pg_trigger where tgrelid='asset_event'::regclass and tgname='asset_attribution_guard') then
        create trigger asset_attribution_guard before insert or update on asset_event for each row execute function protect_action_attribution();
    end if;
end
$$;
