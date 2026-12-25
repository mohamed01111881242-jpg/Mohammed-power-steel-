-- Restaurant catalog and delivery coverage foundation.
-- Public visitors may read active listings; only organization managers may write them.

create table if not exists public.restaurant_menu_items (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 120),
  description text not null default '',
  category text not null default 'عام',
  price_egp numeric(12,2) not null check (price_egp >= 0),
  is_available boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists restaurant_menu_items_org_idx
  on public.restaurant_menu_items(organization_id, display_order, created_at desc);

create table if not exists public.delivery_service_areas (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  city text not null check (length(trim(city)) between 1 and 120),
  district text,
  service_type text not null default 'food'
    check (service_type in ('food','same_day','scheduled','express','parcel')),
  base_fee_egp numeric(12,2) not null default 0 check (base_fee_egp >= 0),
  estimated_minutes integer check (estimated_minutes is null or estimated_minutes > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists delivery_service_areas_org_idx
  on public.delivery_service_areas(organization_id, city, is_active);

alter table public.restaurant_menu_items enable row level security;
alter table public.delivery_service_areas enable row level security;

drop policy if exists restaurant_menu_anon_read on public.restaurant_menu_items;
create policy restaurant_menu_anon_read on public.restaurant_menu_items
for select to anon
using (is_available and exists (
  select 1 from public.organizations o
  where o.id = organization_id and o.account_type = 'restaurant' and o.is_listed = true
));

drop policy if exists restaurant_menu_authenticated_read on public.restaurant_menu_items;
create policy restaurant_menu_authenticated_read on public.restaurant_menu_items
for select to authenticated
using (
  (is_available and exists (
    select 1 from public.organizations o
    where o.id = organization_id and o.account_type = 'restaurant' and o.is_listed = true
  ))
  or private.is_org_member(organization_id)
  or private.is_platform_admin()
);

drop policy if exists restaurant_menu_manager_insert on public.restaurant_menu_items;
create policy restaurant_menu_manager_insert on public.restaurant_menu_items
for insert to authenticated
with check (
  exists (select 1 from public.organizations o
    where o.id = organization_id and o.account_type = 'restaurant')
  and private.has_org_role(organization_id, array['owner','admin','manager'])
);

drop policy if exists restaurant_menu_manager_update on public.restaurant_menu_items;
create policy restaurant_menu_manager_update on public.restaurant_menu_items
for update to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']))
with check (
  private.has_org_role(organization_id, array['owner','admin','manager'])
  and exists (select 1 from public.organizations o
    where o.id = organization_id and o.account_type = 'restaurant')
);

drop policy if exists restaurant_menu_manager_delete on public.restaurant_menu_items;
create policy restaurant_menu_manager_delete on public.restaurant_menu_items
for delete to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']));

drop policy if exists delivery_areas_anon_read on public.delivery_service_areas;
create policy delivery_areas_anon_read on public.delivery_service_areas
for select to anon
using (is_active and exists (
  select 1 from public.organizations o
  where o.id = organization_id and o.account_type = 'delivery_company' and o.is_listed = true
));

drop policy if exists delivery_areas_authenticated_read on public.delivery_service_areas;
create policy delivery_areas_authenticated_read on public.delivery_service_areas
for select to authenticated
using (
  (is_active and exists (
    select 1 from public.organizations o
    where o.id = organization_id and o.account_type = 'delivery_company' and o.is_listed = true
  ))
  or private.is_org_member(organization_id)
  or private.is_platform_admin()
);

drop policy if exists delivery_areas_manager_insert on public.delivery_service_areas;
create policy delivery_areas_manager_insert on public.delivery_service_areas
for insert to authenticated
with check (
  exists (select 1 from public.organizations o
    where o.id = organization_id and o.account_type = 'delivery_company')
  and private.has_org_role(organization_id, array['owner','admin','manager'])
);

drop policy if exists delivery_areas_manager_update on public.delivery_service_areas;
create policy delivery_areas_manager_update on public.delivery_service_areas
for update to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']))
with check (
  private.has_org_role(organization_id, array['owner','admin','manager'])
  and exists (select 1 from public.organizations o
    where o.id = organization_id and o.account_type = 'delivery_company')
);

drop policy if exists delivery_areas_manager_delete on public.delivery_service_areas;
create policy delivery_areas_manager_delete on public.delivery_service_areas
for delete to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']));

grant select on public.restaurant_menu_items, public.delivery_service_areas to anon, authenticated;
grant insert, update, delete on public.restaurant_menu_items, public.delivery_service_areas to authenticated;
