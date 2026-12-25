create table if not exists public.restaurant_order_items (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null references public.service_requests(id) on delete cascade,
 restaurant_organization_id uuid not null references public.organizations(id) on delete restrict,
 menu_item_id uuid null references public.restaurant_menu_items(id) on delete set null,
 item_name text not null check (length(trim(item_name)) between 1 and 160),
 variant_name text not null default 'السعر الأساسي' check (length(variant_name) <= 120),
 quantity integer not null check (quantity between 1 and 50),
 unit_price_egp numeric(12,2) not null check (unit_price_egp >= 0),
 addons jsonb not null default '[]'::jsonb check (jsonb_typeof(addons)='array' and jsonb_array_length(addons)<=20),
 extras_total_egp numeric(12,2) not null default 0 check (extras_total_egp >= 0),
 line_total_egp numeric(12,2) not null check (line_total_egp >= 0),
 created_at timestamptz not null default now(),
 constraint restaurant_order_items_total_check check (line_total_egp = round((unit_price_egp + extras_total_egp) * quantity,2))
);
create index if not exists restaurant_order_items_request_idx on public.restaurant_order_items(request_id);
create index if not exists restaurant_order_items_restaurant_idx on public.restaurant_order_items(restaurant_organization_id,created_at desc);
alter table public.restaurant_order_items enable row level security;
drop policy if exists restaurant_order_items_customer_insert on public.restaurant_order_items;
create policy restaurant_order_items_customer_insert on public.restaurant_order_items
 for insert to authenticated
 with check (
  exists (
   select 1 from public.service_requests r
   where r.id=request_id and r.request_type='food_order'
    and r.targeted_provider_organization_id=restaurant_organization_id
    and private.is_org_member(r.organization_id)
    and r.created_by=(select auth.uid())
  )
  and exists(select 1 from public.organizations o where o.id=restaurant_organization_id and o.account_type='restaurant')
 );
drop policy if exists restaurant_order_items_parties_select on public.restaurant_order_items;
create policy restaurant_order_items_parties_select on public.restaurant_order_items
 for select to authenticated
 using (
  exists(select 1 from public.service_requests r
   where r.id=request_id
    and (private.is_org_member(r.organization_id) or private.is_org_member(restaurant_organization_id))
  )
 );
grant select,insert on public.restaurant_order_items to authenticated;
comment on table public.restaurant_order_items is 'Immutable item snapshots for food orders; readable only by the customer and target restaurant organization members.';
