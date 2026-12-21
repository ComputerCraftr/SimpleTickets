-- The caller supplies the report dates, grouping, filters and actor identities.
-- PostgreSQL ranks authorized intervals before the application fetches a page.
with params as not materialized (
    select ?::date as lo, ?::date as hi, ?::text as dimension, ?::text as search,
           ?::bigint as company, ?::bigint as site, ?::bigint as category,
           ?::bigint as holder, ?::bigint as aid, ?::bigint as detail, ?::text as currency,
           ?::bigint as actor, ?::bigint as effective_uid, ?::boolean as exporting,
           ?::bigint as page_start, ?::bigint as page_end
), grants as materialized (
    select m.user_id, u.company_id, sc.scope, p.code, us.site_location_id
    from params z join current_membership m on m.user_id in (z.actor,z.effective_uid)
    join "user" u on u.id=m.user_id and u.is_active
    join inventory_scope sc on sc.role_id=m.role_id
    join role_permission rp on rp.role_id=m.role_id
    join permission p on p.id=rp.permission_id
    left join user_site_location us on us.user_id=m.user_id and sc.scope='sites'
    where p.code in ('inventory.report','inventory.cost','inventory.export')
), candidates as (
    select a.id, a.company_id, a.group_ref, coalesce(ic.code,'') as currency,
           least((a.created at time zone 'UTC')::date, valuation.first_day) as first_day
    from asset a cross join params z
    left join inventory_currency ic on ic.company_id=a.company_id
    left join (
        select asset_id, min(effective) as first_day from asset_event where kind='value' group by asset_id
    ) valuation on valuation.asset_id=a.id
    where (z.company is null or a.company_id=z.company)
      and (z.detail is null or (coalesce(ic.code,'')=z.currency and
           case z.dimension when 'company' then a.company_id when 'category' then a.group_ref
                when 'id' then a.id else z.detail end=z.detail))
      and (z.category is null or a.group_ref=z.category)
      and (z.aid is null or a.id=z.aid)
      and (z.search='' or strpos(lower(a.tag || ' ' || a.name),lower(z.search))>0)
      and least((a.created at time zone 'UTC')::date, valuation.first_day)<=z.hi
), moves as (
    select distinct on (asset_id,d) asset_id,site,holder,d,company_id,group_ref,currency
    from (
        select asset_id,asset_event.site,asset_event.holder,asset_event.id,candidates.company_id,candidates.group_ref,candidates.currency,case when kind='register' then candidates.first_day else effective end d
        from asset_event join candidates on candidates.id=asset_event.asset_id cross join params where kind='register' or (kind in ('assign','accept') and effective<=hi)
    ) m order by asset_id,d,id desc
), periods as (
    select *,lead(d) over (partition by asset_id order by d) as next_day from moves
), visible as (
    select p.asset_id as id,p.currency,p.site,p.holder,greatest(z.lo,p.d) as x,least(z.hi,p.next_day-1) as y,
           case z.dimension when 'company' then p.company_id when 'category' then p.group_ref
                when 'site' then p.site when 'user' then coalesce(p.holder,0) else p.asset_id end as gid
    from periods p cross join params z
    where (p.next_day is null or p.next_day>z.lo)
      and (z.site is null or p.site=z.site)
      and (z.holder is null or coalesce(p.holder,0)=z.holder)
      and not exists (
        select from (values (z.actor),(z.effective_uid)) as who(uid)
        cross join (values ('inventory.report'),('inventory.cost')) as needed(code)
        where not exists (
            select from grants g where g.user_id=who.uid and g.code=needed.code and
            (g.scope='all' or (g.scope='personal' and g.user_id=p.holder and g.company_id=p.company_id)
             or (g.scope='company' and g.company_id=p.company_id)
             or (g.scope='sites' and g.site_location_id=p.site))))
), ranked as (
    select v.*,dense_rank() over(order by v.gid,v.currency) as grp,
           row_number() over(order by v.gid,v.currency,v.id,v.x) as pos
    from visible v cross join params z
    where z.detail is null or (v.gid=z.detail and v.currency=z.currency)
), counted as (
    select *,max(grp) over () as groups_total,count(*) over () as rows_total from ranked
)
select r.id,r.site,r.holder,r.x,r.y,r.gid,r.currency,
       case when z.detail is null then r.groups_total else r.rows_total end, r.rows_total
from counted r cross join params z
where z.exporting or (case when z.detail is null then r.grp else r.pos end between z.page_start and z.page_end)
order by r.pos
