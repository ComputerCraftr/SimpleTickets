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
  select * from membership where granted_at <= current_timestamp and (revoked_at is null or revoked_at > current_timestamp);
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
