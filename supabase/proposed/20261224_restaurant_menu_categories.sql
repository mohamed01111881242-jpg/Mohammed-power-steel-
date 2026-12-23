-- PROPOSED ONLY: do not apply to production before isolated PostgreSQL validation.
-- Adds first-class restaurant menu categories while preserving the legacy text column.
begin;

create table if not exists public.restaurant_menu_categories (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 80),
  display_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists restaurant_menu_categories_org_name_uq
  on public.restaurant_menu_categories (organization_id, lower(btrim(name)));
create index if not exists restaurant_menu_categories_org_order_idx
  on public.restaurant_menu_categories (organization_id, display_order, name);

alter table public.restaurant_menu_categories enable row level security;

-- Explicit Data API privileges; RLS remains the row-level authorization boundary.
revoke all privileges on table public.restaurant_menu_categories from public, anon;
grant select, insert, update, delete on public.restaurant_menu_categories to authenticated;

drop policy if exists restaurant_menu_categories_manager_all
  on public.restaurant_menu_categories;
create policy restaurant_menu_categories_manager_all
  on public.restaurant_menu_categories
  for all to authenticated
  using (
    exists (
      select 1 from public.memberships m
      where m.organization_id = restaurant_menu_categories.organization_id
        and m.user_id = auth.uid()
        and m.member_role in ('owner','admin','manager')
    )
  )
  with check (
    exists (
      select 1 from public.memberships m
      join public.organizations o on o.id = m.organization_id
      where m.organization_id = restaurant_menu_categories.organization_id
        and m.user_id = auth.uid()
        and m.member_role in ('owner','admin','manager')
        and o.account_type = 'restaurant'
    )
  );

-- Anonymous clients must not query this table directly. The public SECURITY DEFINER storefront RPC applies tenant publication and license gates.

do $constraint$
begin
 if not exists(select 1 from pg_constraint where conname='restaurant_menu_categories_org_id_uq' and conrelid='public.restaurant_menu_categories'::regclass) then
  alter table public.restaurant_menu_categories add constraint restaurant_menu_categories_org_id_uq unique(organization_id,id);
 end if;
end
$constraint$;
alter table public.restaurant_menu_items add column if not exists category_id uuid;
do $constraint$
begin
 if not exists(select 1 from pg_constraint where conname='restaurant_menu_items_category_org_fk' and conrelid='public.restaurant_menu_items'::regclass) then
  alter table public.restaurant_menu_items add constraint restaurant_menu_items_category_org_fk
   foreign key(organization_id,category_id) references public.restaurant_menu_categories(organization_id,id) on delete restrict;
 end if;
end
$constraint$;

-- Keep the legacy text field synchronized for older clients and integrations.
create or replace function public.sync_restaurant_menu_category_name()
returns trigger
language plpgsql
security definer
set search_path to ''
as $trigger$
begin
  update public.restaurant_menu_items
     set category = new.name
   where category_id = new.id;
  return new;
end;
$trigger$;

drop trigger if exists sync_restaurant_menu_category_name
  on public.restaurant_menu_categories;
create trigger sync_restaurant_menu_category_name
after update of name on public.restaurant_menu_categories
for each row
when (old.name is distinct from new.name)
execute function public.sync_restaurant_menu_category_name();

-- Backfill existing free-text categories without changing item names, prices or availability.
insert into public.restaurant_menu_categories (organization_id, name, display_order)
select legacy_categories.organization_id, legacy_categories.name,
       (row_number() over (partition by legacy_categories.organization_id order by legacy_categories.name)-1)::integer
from (
  select distinct mi.organization_id, btrim(coalesce(nullif(mi.category,''),'عام')) as name
  from public.restaurant_menu_items mi
) legacy_categories
where not exists (
  select 1 from public.restaurant_menu_categories c
  where c.organization_id = legacy_categories.organization_id
    and lower(btrim(c.name)) = lower(btrim(legacy_categories.name))
)
on conflict do nothing;

update public.restaurant_menu_items mi
set category_id = c.id
from public.restaurant_menu_categories c
where c.organization_id = mi.organization_id
  and lower(btrim(c.name)) = lower(btrim(coalesce(nullif(mi.category,''),'عام')))
  and mi.category_id is null;

-- Keep the existing public storefront contract compatible and add explicit category records.
create or replace function public.commercial_public_tenant_storefront(
  p_slug text default null,
  p_host text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_result jsonb;
begin
 if (nullif(lower(btrim(coalesce(p_slug,''))),'') is null)
    = (nullif(lower(btrim(coalesce(p_host,''))),'') is null) then
  raise exception 'provide exactly one public slug or verified host' using errcode='22023';
 end if;

 select jsonb_build_object(
  'brand_name',coalesce(b.brand_name,t.display_name),
  'logo_url',b.logo_url,'primary_color',b.primary_color,'accent_color',b.accent_color,
  'public_slug',b.public_slug,
  'restaurants',coalesce((
   select jsonb_agg(jsonb_build_object(
    'organization_id',o.id,'name',o.name,'description',o.description,
    'city',o.city,'phone',o.phone,
    'categories',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',c.id,'name',c.name,'display_order',c.display_order
      ) order by c.display_order,c.name)
      from public.restaurant_menu_categories c
      where c.organization_id=o.id and c.is_active=true
    ),'[]'::jsonb),
    'menu',coalesce((
     select jsonb_agg(jsonb_build_object(
      'id',mi.id,'name',mi.name,'description',mi.description,
      'category',coalesce(c.name,mi.category,'عام'),
      'category_id',mi.category_id,
      'price_egp',mi.price_egp,
      'image_url',mi.image_url,'price_options',mi.price_options,'addons',mi.addons
     ) order by mi.display_order,mi.name)
     from public.restaurant_menu_items mi
     left join public.restaurant_menu_categories c on c.id=mi.category_id
     where mi.organization_id=o.id and mi.is_available=true
       and (c.id is null or c.is_active=true)
    ),'[]'::jsonb)
   ) order by o.name)
   from (
    select x.organization_id from commercial.tenant_organization_links x
    where x.tenant_id=t.id and x.unit_type='restaurant' and x.status='active'
    union
    select br.branch_organization_id from commercial.tenant_branches br
    where br.tenant_id=t.id and br.branch_status='active'
   ) visible_restaurants
   join public.organizations o on o.id=visible_restaurants.organization_id
   where o.account_type='restaurant' and o.is_listed=true
    and exists(select 1 from public.restaurant_menu_items mi
      left join public.restaurant_menu_categories c on c.id=mi.category_id
      where mi.organization_id=o.id and mi.is_available=true
        and (c.id is null or c.is_active=true))
  ),'[]'::jsonb)
 ) into v_result
 from commercial.business_tenants t
 join commercial.tenant_branding b on b.tenant_id=t.id
 where t.status='active' and b.public_enabled=true
  and (
   (nullif(lower(btrim(coalesce(p_slug,''))),'') is not null
    and lower(b.public_slug)=lower(btrim(p_slug)))
   or
   (nullif(lower(btrim(coalesce(p_host,''))),'') is not null
    and b.custom_domain_status='verified'
    and lower(b.custom_domain)=lower(btrim(p_host)))
  )
  and exists(
   select 1 from commercial.tenant_licenses l
   join commercial.products p on p.id=l.product_id
   join commercial.license_entitlements le on le.license_id=l.id
   where l.tenant_id=t.id and p.code in ('maaref_core','digital_menu')
    and p.lifecycle_status in ('pilot','available')
    and l.status in ('trialing','active','grace')
    and (l.starts_at is null or l.starts_at<=now())
    and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
    and (l.grace_ends_at is null or l.grace_ends_at>now())
    and le.entitlement_key='restaurants.max'
    and case when jsonb_typeof(le.entitlement_value)='number'
      then (le.entitlement_value #>> '{}')::integer else 0 end > 0
  );
 return v_result;
end;
$function$;

commit;
