do $$
begin
    if to_regrole('simpletickets_schema_owner') is null
       or to_regrole('simpletickets_deploy') is null
       or to_regrole('simpletickets_app') is null then
        raise exception 'Provision SimpleTickets roles before applying migrations';
    end if;
    if exists (
        select from pg_roles r
        where r.rolname in ('simpletickets_schema_owner', 'simpletickets_app', 'simpletickets_deploy')
          and (r.rolsuper or r.rolcreaterole or r.rolcreatedb or r.rolreplication
               or r.rolbypassrls or r.rolinherit
               or r.rolcanlogin <> (r.rolname <> 'simpletickets_schema_owner')
               or exists (
                   select from pg_auth_members m where m.member = r.oid
                     and (r.rolname <> 'simpletickets_deploy'
                          or m.roleid <> 'simpletickets_schema_owner'::regrole
                          or m.admin_option or m.inherit_option or not m.set_option)
               ))
    ) then
        raise exception 'Unexpected privileges or role membership on a SimpleTickets role';
    end if;
end
$$;
