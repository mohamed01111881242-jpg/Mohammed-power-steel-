
create table if not exists public.marketplace_promotions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict default auth.uid(),
  title text not null check (char_length(trim(title)) between 4 and 120),
  description text not null default '' check (char_length(description) <= 1000),
  promotion_type text not null default 'service' check (promotion_type in ('service','product','restaurant','delivery')),
  discount_type text not null default 'none' check (discount_type in ('none','percentage','fixed')),
  discount_value numeric(12,2),
  original_price numeric(12,2),
  promotional_price numeric(12,2),
  image_url text,
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  placement text not null default 'standard' check (placement in ('standard','featured')),
  status text not null default 'pending' check (status in ('pending','active','paused','rejected','expired')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint marketplace_promotions_dates check (ends_at > starts_at),
  constraint marketplace_promotions_discount check (
    (discount_type = 'none' and discount_value is null)
    or (discount_type in ('percentage','fixed') and discount_value > 0)
  ),
  constraint marketplace_promotions_prices check (
    (original_price is null and promotional_price is null)
    or (original_price > 0 and promotional_price >= 0 and promotional_price <= original_price)
  )
);
create index if not exists marketplace_promotions_public_idx
  on public.marketplace_promotions(status, starts_at, ends_at, placement);
create index if not exists marketplace_promotions_org_idx
  on public.marketplace_promotions(organization_id, created_at desc);
alter table public.marketplace_promotions enable row level security;
drop policy if exists marketplace_promotions_public_read on public.marketplace_promotions;
create policy marketplace_promotions_public_read
on public.marketplace_promotions for select to anon, authenticated
using (
  status = 'active'
  and starts_at <= now()
  and ends_at > now()
  and exists (
    select 1 from public.organizations o
    where o.id = organization_id and o.is_listed = true
  )
);
drop policy if exists marketplace_promotions_org_read on public.marketplace_promotions;
create policy marketplace_promotions_org_read
on public.marketplace_promotions for select to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']::text[]));
drop policy if exists marketplace_promotions_org_insert on public.marketplace_promotions;
create policy marketplace_promotions_org_insert
on public.marketplace_promotions for insert to authenticated
with check (
  created_by = (select auth.uid())
  and status = 'pending'
  and private.has_org_role(organization_id, array['owner','admin','manager']::text[])
);
drop policy if exists marketplace_promotions_org_update on public.marketplace_promotions;
create policy marketplace_promotions_org_update
on public.marketplace_promotions for update to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']::text[]))
with check (
  private.has_org_role(organization_id, array['owner','admin','manager']::text[])
  and status in ('pending','paused')
);
grant select on public.marketplace_promotions to anon, authenticated;
grant insert, update on public.marketplace_promotions to authenticated;
