-- Disposable database only. Requires the seeded administrator.
begin;
do $$
declare
    actor_id bigint;
    company_key bigint;
    site_key bigint;
    category_key bigint;
    item record;
    currency_code text;
    group_no integer;
begin
    select min(m.user_id) into strict actor_id
    from current_membership m join role r on r.id = m.role_id where r.code = 'admin';
    if actor_id is null then raise exception 'Seed an administrator first'; end if;
    if exists (select from company where name like 'Scale Fixture %') then
        raise exception 'Scale fixture already exists';
    end if;
    for group_no in 1..2 loop
        currency_code := case group_no when 1 then 'USD' else 'EUR' end;
        insert into company(name) values ('Scale Fixture ' || currency_code) returning id into company_key;
        insert into site_location(company_id, code, name) values (company_key, 'SCALE-' || currency_code, 'Scale ' || currency_code) returning id into site_key;
        insert into inventory_currency(company_id, code) values (company_key, currency_code);
        insert into asset_category(company_id, name, life, residual) values (company_key, 'Scale category', 365, 0) returning id into category_key;
        for item in
            insert into asset(company_id, tag, name, group_ref, site, created)
            select company_key, 'SCALE-' || n, 'Scale asset ' || n, category_key, site_key, '2025-01-01 00:00:00+00'
            from generate_series((group_no - 1) * 5000 + 1, group_no * 5000) n
            returning id, site
        loop
            insert into asset_event(asset_id, actor, recorded, effective, kind, note, site, life, residual)
            values (item.id, actor_id, '2025-01-01 00:00:00+00', '2025-01-01', 'register', 'Fixture', item.site, 365, 0);
            insert into asset_event(asset_id, actor, recorded, effective, kind, note, site, amount, life, residual, currency)
            values (item.id, actor_id, '2025-01-01 00:00:00+00', '2025-01-01', 'value', 'Fixture', item.site, 365000, 365, 0, currency_code);
        end loop;
    end loop;
end
$$;
commit;
