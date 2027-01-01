begin;

-- Account-backed favorites for the customer marketplace catalog.
-- The browser may keep a local cache for guests, but authenticated favorites
-- are owned by auth.uid() and cannot be written by direct table access.

create table if not exists public.customer_marketplace_product_favorites (
  user_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.marketplace_products(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, product_id)
);

create index if not exists customer_marketplace_product_favorites_recent_idx
  on public.customer_marketplace_product_favorites(user_id, created_at desc);

alter table public.customer_marketplace_product_favorites enable row level security;

drop policy if exists customer_marketplace_product_favorites_owner_read
  on public.customer_marketplace_product_favorites;
create policy customer_marketplace_product_favorites_owner_read
on public.customer_marketplace_product_favorites
for select to authenticated
using (user_id = (select auth.uid()));

revoke all on table public.customer_marketplace_product_favorites from public, anon, authenticated;
grant select on table public.customer_marketplace_product_favorites to authenticated;

create or replace function public.save_customer_marketplace_product_favorite(p_product_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_product_id is null or not exists (
    select 1
    from public.marketplace_products p
    where p.id = p_product_id
      and p.status = 'active'
      and p.is_available = true
  ) then
    raise exception 'Product is not available';
  end if;

  insert into public.customer_marketplace_product_favorites(user_id, product_id)
  values (v_user_id, p_product_id)
  on conflict (user_id, product_id) do nothing;
  return true;
end;
$function$;

create or replace function public.delete_customer_marketplace_product_favorite(p_product_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  delete from public.customer_marketplace_product_favorites
  where user_id = v_user_id and product_id = p_product_id;
  return true;
end;
$function$;

revoke all on function public.save_customer_marketplace_product_favorite(uuid) from public, anon;
grant execute on function public.save_customer_marketplace_product_favorite(uuid) to authenticated;
revoke all on function public.delete_customer_marketplace_product_favorite(uuid) from public, anon;
grant execute on function public.delete_customer_marketplace_product_favorite(uuid) to authenticated;

commit;
