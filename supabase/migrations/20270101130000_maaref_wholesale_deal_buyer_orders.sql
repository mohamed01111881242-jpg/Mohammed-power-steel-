-- Maaref wholesale deal orders: Maaref is the supplier; customer and restaurant are buyers.
-- This migration supersedes the earlier restaurant-participation model. Feature branch only.
begin;

drop function if exists public.create_food_order_from_platform_deal_atomic_v1(uuid,uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text);
drop function if exists public.submit_platform_deal_participation(uuid,uuid,numeric,text);
drop function if exists public.admin_review_platform_deal_participation(uuid,text);

-- Remove the legacy RLS dependency before dropping its referenced column.
drop policy if exists platform_deal_orders_parties_read on public.platform_deal_orders;

alter table public.platform_deal_orders
  drop column if exists participation_id,
  drop column if exists restaurant_organization_id,
  add column if not exists buyer_organization_id uuid references public.organizations(id) on delete restrict,
  add column if not exists quantity integer,
  add column if not exists total_price_egp numeric(12,2),
  add column if not exists delivery_address text,
  add column if not exists idempotency_key uuid;

alter table public.platform_deal_orders
  alter column buyer_organization_id set not null,
  alter column quantity set not null,
  alter column total_price_egp set not null,
  alter column delivery_address set not null,
  alter column idempotency_key set not null;

alter table public.platform_deal_orders
  add constraint platform_deal_orders_quantity_positive check (quantity between 1 and 1000),
  add constraint platform_deal_orders_total_positive check (total_price_egp > 0),
  add constraint platform_deal_orders_idempotency_unique unique (created_by,idempotency_key);

drop policy if exists platform_deal_orders_parties_read on public.platform_deal_orders;
create policy platform_deal_orders_buyer_read
on public.platform_deal_orders for select to authenticated
using (
  private.is_platform_admin()
  or private.has_org_role(buyer_organization_id,array['owner','admin','manager'])
);
revoke all on public.platform_deal_orders from anon, authenticated;
grant select on public.platform_deal_orders to authenticated;

create or replace function public.create_platform_deal_purchase_atomic_v1(
  p_platform_deal_id uuid,
  p_idempotency_key uuid,
  p_buyer_organization_id uuid,
  p_quantity integer,
  p_delivery_address text,
  p_note text default null
) returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_deal record;
  v_buyer_type text;
  v_buyer_city text;
  v_request_id uuid;
  v_existing_request uuid;
  v_total numeric(12,2);
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if p_idempotency_key is null then raise exception 'Idempotency key is required'; end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 1000 then
    raise exception 'Quantity must be between 1 and 1000';
  end if;
  if char_length(btrim(coalesce(p_delivery_address,''))) not between 5 and 500 then
    raise exception 'A valid delivery address is required';
  end if;
  if not private.has_org_role(p_buyer_organization_id,array['owner','admin','manager','member']) then
    raise exception 'Buyer organization membership required' using errcode='42501';
  end if;

  select o.account_type,o.city into v_buyer_type,v_buyer_city
  from public.organizations o where o.id=p_buyer_organization_id;
  if v_buyer_type not in ('customer','restaurant') then
    raise exception 'Only customer and restaurant organizations can buy Maaref wholesale deals';
  end if;

  select request_id into v_existing_request
  from public.platform_deal_orders
  where created_by=(select auth.uid()) and idempotency_key=p_idempotency_key;
  if v_existing_request is not null then return v_existing_request; end if;

  select d.id,d.title,d.customer_price_egp,d.minimum_order_quantity
  into v_deal
  from public.platform_deals d
  where d.id=p_platform_deal_id and d.status='active'
    and d.starts_at<=now() and d.ends_at>now()
  for share;
  if v_deal.id is null then raise exception 'This Maaref deal has expired or is unavailable'; end if;
  if p_quantity < v_deal.minimum_order_quantity then
    raise exception 'Order quantity is below the deal minimum of %',v_deal.minimum_order_quantity;
  end if;

  v_total := (v_deal.customer_price_egp * p_quantity)::numeric(12,2);
  v_request_id := pg_catalog.gen_random_uuid();
  insert into public.service_requests(id,created_by,title,details,city,request_type)
  values (
    v_request_id,(select auth.uid()),
    left('[طلب جملة من معارف] '||v_deal.title,200),
    left('الكمية: '||p_quantity||E'\\nعنوان التوريد: '||btrim(p_delivery_address)||E'\\nإجمالي الصفقة: '||v_total||' جنيه'||E'\\n'||coalesce(p_note,''),2000),
    coalesce(v_buyer_city,'غير محدد'),'platform_deal_order'
  );

  insert into public.platform_deal_orders(
    request_id,deal_id,buyer_organization_id,quantity,total_price_egp,
    delivery_address,customer_price_egp,created_by,idempotency_key
  ) values (
    v_request_id,p_platform_deal_id,p_buyer_organization_id,p_quantity,v_total,
    btrim(p_delivery_address),v_deal.customer_price_egp,(select auth.uid()),p_idempotency_key
  );
  return v_request_id;
end;
$function$;

revoke all on function public.create_platform_deal_purchase_atomic_v1(uuid,uuid,uuid,integer,text,text) from public,anon;
grant execute on function public.create_platform_deal_purchase_atomic_v1(uuid,uuid,uuid,integer,text,text) to authenticated;

commit;
