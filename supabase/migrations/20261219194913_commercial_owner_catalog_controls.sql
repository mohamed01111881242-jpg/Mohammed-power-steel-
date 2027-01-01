-- Owner controls for product lifecycle, plans and reseller grant revocation.
-- Revocation blocks future license issuance; existing customer licenses remain intact.

begin;

alter table commercial.reseller_product_grants
  add column if not exists revoked_at timestamptz;

create or replace function public.commercial_owner_revoke_reseller_product_grant(
  p_grant_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  update commercial.reseller_product_grants
  set revoked_at = coalesce(revoked_at, now())
  where id = p_grant_id;

  if not found then
    raise exception 'product grant not found' using errcode = '22023';
  end if;
end;
$$;

create or replace function public.commercial_owner_set_product_lifecycle(
  p_product_id uuid,
  p_lifecycle_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_lifecycle_status not in ('planned','in_development','pilot','available','retired') then
    raise exception 'invalid product lifecycle status' using errcode = '22023';
  end if;

  update commercial.products
  set lifecycle_status = p_lifecycle_status, updated_at = now()
  where id = p_product_id;

  if not found then
    raise exception 'product not found' using errcode = '22023';
  end if;
end;
$$;

create or replace function public.commercial_owner_create_product_plan(
  p_product_id uuid,
  p_code text,
  p_name text,
  p_currency text,
  p_price numeric,
  p_billing_period text,
  p_is_active boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_code is null or p_code !~ '^[a-z][a-z0-9_]{1,63}$'
     or char_length(btrim(coalesce(p_name,''))) not between 2 and 120
     or p_currency is null or p_currency !~ '^[A-Z]{3}$'
     or p_price is null or p_price < 0
     or p_billing_period not in ('monthly','quarterly','yearly','one_time','custom') then
    raise exception 'invalid product plan details' using errcode = '22023';
  end if;
  if not exists (
    select 1 from commercial.products p
    where p.id = p_product_id and p.lifecycle_status <> 'retired'
  ) then
    raise exception 'product not found or retired' using errcode = '22023';
  end if;

  insert into commercial.product_plans(
    product_id, code, name, currency, price, billing_period, is_active
  )
  values (
    p_product_id, p_code, btrim(p_name), p_currency, round(p_price,2),
    p_billing_period, coalesce(p_is_active,false)
  )
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.commercial_owner_revoke_reseller_product_grant(uuid) from public, anon, authenticated;
revoke all on function public.commercial_owner_set_product_lifecycle(uuid,text) from public, anon, authenticated;
revoke all on function public.commercial_owner_create_product_plan(uuid,text,text,text,numeric,text,boolean) from public, anon, authenticated;

grant execute on function public.commercial_owner_revoke_reseller_product_grant(uuid) to authenticated;
grant execute on function public.commercial_owner_set_product_lifecycle(uuid,text) to authenticated;
grant execute on function public.commercial_owner_create_product_plan(uuid,text,text,text,numeric,text,boolean) to authenticated;

commit;
