
create table if not exists public.restaurant_menu_items (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  description text not null default '',
  category text not null default 'عام',
  price_egp numeric(12,2) not null check (price_egp >= 0),
  image_url text,
  is_available boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists restaurant_menu_items_org_available_idx
  on public.restaurant_menu_items (organization_id, is_available, display_order);

alter table public.restaurant_menu_items enable row level security;
grant select on public.restaurant_menu_items to anon, authenticated;
grant insert, update, delete on public.restaurant_menu_items to authenticated;

drop policy if exists "Public can view listed restaurant menus" on public.restaurant_menu_items;
create policy "Public can view listed restaurant menus"
on public.restaurant_menu_items for select
to anon, authenticated
using (
  is_available = true and exists (
    select 1 from public.organizations o
    where o.id = organization_id
      and o.account_type = 'restaurant'
      and o.is_listed = true
  )
);

drop policy if exists "Restaurant managers manage menu" on public.restaurant_menu_items;
create policy "Restaurant managers manage menu"
on public.restaurant_menu_items for all
to authenticated
using (
  exists (
    select 1 from public.memberships m
    where m.organization_id = restaurant_menu_items.organization_id
      and m.user_id = (select auth.uid())
      and m.member_role in ('owner','admin','manager')
  )
)
with check (
  exists (
    select 1 from public.organizations o
    where o.id = organization_id and o.account_type = 'restaurant'
  )
  and exists (
    select 1 from public.memberships m
    where m.organization_id = restaurant_menu_items.organization_id
      and m.user_id = (select auth.uid())
      and m.member_role in ('owner','admin','manager')
  )
);

create table if not exists public.delivery_service_areas (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  city text not null check (length(trim(city)) > 0),
  district text,
  service_type text not null default 'same_day'
    check (service_type in ('same_day','scheduled','express','parcel','food')),
  base_fee_egp numeric(12,2) not null default 0 check (base_fee_egp >= 0),
  estimated_minutes integer check (estimated_minutes is null or estimated_minutes > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists delivery_service_areas_org_active_idx
  on public.delivery_service_areas (organization_id, is_active, city);

alter table public.delivery_service_areas enable row level security;
grant select on public.delivery_service_areas to anon, authenticated;
grant insert, update, delete on public.delivery_service_areas to authenticated;

drop policy if exists "Public can view active delivery areas" on public.delivery_service_areas;
create policy "Public can view active delivery areas"
on public.delivery_service_areas for select
to anon, authenticated
using (
  is_active = true and exists (
    select 1 from public.organizations o
    where o.id = organization_id
      and o.account_type = 'delivery_company'
      and o.is_listed = true
  )
);

drop policy if exists "Delivery managers manage service areas" on public.delivery_service_areas;
create policy "Delivery managers manage service areas"
on public.delivery_service_areas for all
to authenticated
using (
  exists (
    select 1 from public.memberships m
    where m.organization_id = delivery_service_areas.organization_id
      and m.user_id = (select auth.uid())
      and m.member_role in ('owner','admin','manager')
  )
)
with check (
  exists (
    select 1 from public.organizations o
    where o.id = organization_id and o.account_type = 'delivery_company'
  )
  and exists (
    select 1 from public.memberships m
    where m.organization_id = delivery_service_areas.organization_id
      and m.user_id = (select auth.uid())
      and m.member_role in ('owner','admin','manager')
  )
);
