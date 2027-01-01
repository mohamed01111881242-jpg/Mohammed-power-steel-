-- Restored hosted migration 20261202161036: marketplace product catalog.
create table if not exists public.marketplace_products (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  title text not null check (char_length(btrim(title)) between 3 and 160),
  description text not null default '' check (char_length(description)<=3000),
  category text not null default 'عام' check (char_length(category) between 1 and 80),
  sku text,
  price_egp numeric not null check (price_egp>=0),
  compare_at_price_egp numeric check (compare_at_price_egp is null or compare_at_price_egp>=price_egp),
  image_url text,
  stock_quantity integer check (stock_quantity is null or stock_quantity>=0),
  is_available boolean not null default true,
  status text not null default 'pending' check (status in ('draft','pending','active','rejected','paused')),
  moderation_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists marketplace_products_created_by_idx
  on public.marketplace_products(created_by);
create index if not exists marketplace_products_org_idx
  on public.marketplace_products(organization_id,created_at desc);
create unique index if not exists marketplace_products_org_sku_uidx
  on public.marketplace_products(organization_id,lower(sku))
  where sku is not null and btrim(sku)<>'';
create index if not exists marketplace_products_public_idx
  on public.marketplace_products(status,is_available,created_at desc);

alter table public.marketplace_products enable row level security;
revoke all on public.marketplace_products from public,anon,authenticated;
grant select,insert,update,delete on public.marketplace_products to authenticated;
grant all on public.marketplace_products to service_role;

drop policy if exists marketplace_products_admin_moderate on public.marketplace_products;
create policy marketplace_products_admin_moderate
on public.marketplace_products for update to authenticated
using (private.is_platform_admin())
with check (
  private.is_platform_admin()
  and status=any(array['active','rejected','paused','pending'])
);

drop policy if exists marketplace_products_admin_read on public.marketplace_products;
create policy marketplace_products_admin_read
on public.marketplace_products for select to authenticated
using (private.is_platform_admin());

drop policy if exists marketplace_products_org_delete on public.marketplace_products;
create policy marketplace_products_org_delete
on public.marketplace_products for delete to authenticated
using (private.has_org_role(organization_id,array['owner','admin']));

drop policy if exists marketplace_products_org_insert on public.marketplace_products;
create policy marketplace_products_org_insert
on public.marketplace_products for insert to authenticated
with check (
  created_by=(select auth.uid())
  and status=any(array['draft','pending'])
  and private.has_org_role(organization_id,array['owner','admin','manager'])
);

drop policy if exists marketplace_products_org_read on public.marketplace_products;
create policy marketplace_products_org_read
on public.marketplace_products for select to authenticated
using (private.has_org_role(organization_id,array['owner','admin','manager']));

drop policy if exists marketplace_products_org_update on public.marketplace_products;
create policy marketplace_products_org_update
on public.marketplace_products for update to authenticated
using (private.has_org_role(organization_id,array['owner','admin','manager']))
with check (
  private.has_org_role(organization_id,array['owner','admin','manager'])
  and status=any(array['draft','pending','active','rejected','paused'])
);

drop policy if exists marketplace_products_public_read on public.marketplace_products;
create policy marketplace_products_public_read
on public.marketplace_products for select to anon,authenticated
using (
  status='active'
  and is_available=true
  and exists (
    select 1 from public.organizations o
    where o.id=marketplace_products.organization_id and o.is_listed=true
  )
);
