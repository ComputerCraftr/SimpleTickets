-- Stable two-part lock shared by provisioning and every release.
select pg_advisory_xact_lock(1973922301, 1);

-- Do not turn an existing unversioned deployment into a fresh installation.
do $$
declare
    expected_version constant integer := 1;
begin
    if to_regclass('public.schema_migrations') is null and exists (
        select from pg_class where relnamespace = 'public'::regnamespace
    ) then
        raise exception 'Unversioned public schema; use an empty database for this release';
    end if;
    if to_regclass('public.schema_migrations') is not null then
        if (select array_agg(version order by version) from public.schema_migrations)
           is distinct from array[expected_version] then
            raise exception 'Unexpected SimpleTickets migration version; expected version %', expected_version;
        end if;
    end if;
end
$$;
