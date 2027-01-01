-- Replace restaurant-executed deal participation with direct Maaref wholesale/retail sales.
-- Additive feature-branch migration. Never apply to production before full staging/RLS review.
begin;

-- Retire the old restaurant-as-executor flow completely.
drop function if exists public.create_food_order_from_platform_deal_atomic_v1(uuid,uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text);
drop function if exists public.submit_platform_deal_participation(uuid,uuid,numeric,text);
drop function if exists public.admin_review_platform_deal_participation(uuid,text);
-- Retire the intermediate buyer-order RPC; all deal purchases must use the final atomic stock/invoice flow.
drop function if exists public.create_platform_deal_purchase_atomic_v1(uuid,uuid,uuid,integer,text,text);
-- Refuse this model replacement if the legacy workflow already contains orders or participation records.
-- The migration must never silently discard live commercial data.
do $legacy_data_guard$
begin
  if exists (select 1 from public.platform_deal_orders) then
    raise exception 'Maaref deal migration blocked: legacy platform_deal_orders contains records; migrate or reconcile them before replacing the model';
  end if;
  if exists (select 1 from public.platform_deal_participations) then
    raise exception 'Maaref deal migration blocked: legacy platform_deal_participations contains records; migrate or reconcile them before replacing the model';
  end if;
end;
$legacy_data_guard$;

-- Drop without CASCADE: unexpected dependencies must stop the migration, not be removed silently.
drop table if exists public.platform_deal_orders;
drop table if exists public.platform_deal_participations;

alter table public.platform_deals
  drop column if exists restaurant_target_price_egp,
  add column if not exists wholesale_price_egp numeric(12,2),
  add column if not exists stock_quantity integer not null default 0,
  add column if not exists reserved_quantity integer not null default 0,
  add column if not exists sold_quantity integer not null default 0,
  add column if not exists sku text,
  add column if not exists max_quantity_per_order integer not null default 50,
  add column if not exists fulfillment_notes text not null default '',
  add column if not exists updated_at timestamptz not null default now();

alter table public.platform_deals
  drop constraint if exists platform_deals_wholesale_price_check,
  add constraint platform_deals_wholesale_price_check
    check (wholesale_price_egp is null or (wholesale_price_egp > 0 and wholesale_price_egp <= customer_price_egp)),
  drop constraint if exists platform_deals_stock_check,
  add constraint platform_deals_stock_check
    check (stock_quantity >= 0 and reserved_quantity >= 0 and sold_quantity >= 0
      and reserved_quantity + sold_quantity <= stock_quantity),
  drop constraint if exists platform_deals_max_quantity_check,
  add constraint platform_deals_max_quantity_check
    check (max_quantity_per_order between 1 and 10000);

create table if not exists public.platform_wholesale_buyers (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  is_approved boolean not null default false,
  approved_by uuid references auth.users(id),
  approved_at timestamptz,
  notes text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_wholesale_buyer_org_type
    check (organization_id is not null)
);
-- Never expose the wholesale price through the public table grant.
revoke all on public.platform_deals from anon,authenticated;
grant select(id) on public.platform_deals to authenticated;
grant insert,update,delete on public.platform_deals to authenticated;

create or replace view public.platform_deal_public_catalog
with (security_barrier=true)
as
select id,title,description,deal_type,components,original_price_egp,customer_price_egp,
 minimum_order_quantity,quantity_unit,starts_at,duration_hours,ends_at,status,image_url,
 created_at,updated_at,stock_quantity,reserved_quantity,sold_quantity,max_quantity_per_order,
 fulfillment_notes
from public.platform_deals
where status='active' and starts_at<=now() and ends_at>now();
revoke all on public.platform_deal_public_catalog from public;
grant select on public.platform_deal_public_catalog to anon,authenticated;

create or replace function public.list_my_maaref_wholesale_deals_v1(p_buyer_organization_id uuid)
returns table(
 id uuid,title text,description text,deal_type text,components jsonb,
 wholesale_price_egp numeric,minimum_order_quantity integer,max_quantity_per_order integer,
 quantity_unit text,starts_at timestamptz,ends_at timestamptz,image_url text,
 stock_quantity integer,reserved_quantity integer,sold_quantity integer,fulfillment_notes text
)
language plpgsql security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null
  or not private.has_org_role(p_buyer_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations o where o.id=p_buyer_organization_id and o.account_type='restaurant')
  or not exists(select 1 from public.platform_wholesale_buyers b where b.organization_id=p_buyer_organization_id and b.is_approved) then
  raise exception 'Approved restaurant buyer permission required' using errcode='42501';
 end if;
 return query
 select d.id,d.title,d.description,d.deal_type,d.components,d.wholesale_price_egp,
  d.minimum_order_quantity,d.max_quantity_per_order,d.quantity_unit,d.starts_at,d.ends_at,
  d.image_url,d.stock_quantity,d.reserved_quantity,d.sold_quantity,d.fulfillment_notes
 from public.platform_deals d
 where d.status='active' and d.starts_at<=now() and d.ends_at>now()
  and d.wholesale_price_egp is not null
 order by d.ends_at asc;
end;
$function$;
revoke all on function public.list_my_maaref_wholesale_deals_v1(uuid) from public,anon;
grant execute on function public.list_my_maaref_wholesale_deals_v1(uuid) to authenticated;

create or replace function public.admin_list_maaref_deals_v1()
returns table(
 id uuid,title text,status text,customer_price_egp numeric,wholesale_price_egp numeric,
 quantity_unit text,minimum_order_quantity integer,max_quantity_per_order integer,
 stock_quantity integer,reserved_quantity integer,sold_quantity integer,
 starts_at timestamptz,ends_at timestamptz
)
language plpgsql security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query select d.id,d.title,d.status,d.customer_price_egp,d.wholesale_price_egp,
  d.quantity_unit,d.minimum_order_quantity,d.max_quantity_per_order,d.stock_quantity,
  d.reserved_quantity,d.sold_quantity,d.starts_at,d.ends_at
 from public.platform_deals d order by d.created_at desc limit 100;
end;
$function$;
revoke all on function public.admin_list_maaref_deals_v1() from public,anon;
grant execute on function public.admin_list_maaref_deals_v1() to authenticated;

alter table public.platform_wholesale_buyers enable row level security;
drop policy if exists platform_wholesale_buyers_admin_manage on public.platform_wholesale_buyers;
create policy platform_wholesale_buyers_admin_manage
on public.platform_wholesale_buyers for all to authenticated
using (private.is_platform_admin())
with check (private.is_platform_admin());
drop policy if exists platform_wholesale_buyers_self_read on public.platform_wholesale_buyers;
create policy platform_wholesale_buyers_self_read
on public.platform_wholesale_buyers for select to authenticated
using (private.has_org_role(organization_id,array['owner','admin','manager']));
revoke all on public.platform_wholesale_buyers from anon, authenticated;
grant select on public.platform_wholesale_buyers to authenticated;
grant insert, update, delete on public.platform_wholesale_buyers to authenticated;

create table public.platform_deal_orders (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.platform_deals(id) on delete restrict,
  buyer_user_id uuid not null references auth.users(id),
  buyer_type text not null check (buyer_type in ('customer','restaurant')),
  buyer_organization_id uuid references public.organizations(id) on delete restrict,
  idempotency_key uuid not null,
  quantity integer not null check (quantity between 1 and 10000),
  unit_price_egp numeric(12,2) not null check (unit_price_egp > 0),
  total_egp numeric(12,2) not null check (total_egp > 0),
  status text not null default 'confirmed'
    check (status in ('confirmed','preparing','ready','out_for_delivery','delivered','cancelled','refunded')),
  contact_name text not null,
  contact_phone text not null,
  delivery_address text not null,
  delivery_city text not null,
  delivery_latitude double precision,
  delivery_longitude double precision,
  order_note text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (buyer_user_id,idempotency_key),
  constraint platform_deal_buyer_identity_check check (
    (buyer_type='customer' and buyer_organization_id is null)
    or (buyer_type='restaurant' and buyer_organization_id is not null)
  )
);
create index platform_deal_orders_buyer_idx
  on public.platform_deal_orders(buyer_user_id,created_at desc);
create index platform_deal_orders_deal_idx
  on public.platform_deal_orders(deal_id,created_at desc);
alter table public.platform_deal_orders enable row level security;
create policy platform_deal_orders_buyer_read
on public.platform_deal_orders for select to authenticated
using (
  private.is_platform_admin()
  or buyer_user_id=(select auth.uid())
  or (buyer_organization_id is not null and
      private.has_org_role(buyer_organization_id,array['owner','admin','manager']))
);
revoke all on public.platform_deal_orders from anon, authenticated;
grant select on public.platform_deal_orders to authenticated;

create table public.platform_deal_invoices (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.platform_deal_orders(id) on delete restrict,
  invoice_number text not null unique,
  buyer_type text not null check (buyer_type in ('customer','restaurant')),
  subtotal_egp numeric(12,2) not null check (subtotal_egp > 0),
  total_egp numeric(12,2) not null check (total_egp > 0),
  issued_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
alter table public.platform_deal_invoices enable row level security;
create policy platform_deal_invoices_buyer_read
on public.platform_deal_invoices for select to authenticated
using (
 private.is_platform_admin()
 or exists(select 1 from public.platform_deal_orders o
   where o.id=order_id and (o.buyer_user_id=(select auth.uid())
    or (o.buyer_organization_id is not null and
        private.has_org_role(o.buyer_organization_id,array['owner','admin','manager']))))
);
revoke all on public.platform_deal_invoices from anon, authenticated;
grant select on public.platform_deal_invoices to authenticated;

create table public.platform_deal_fulfillment (
  order_id uuid primary key references public.platform_deal_orders(id) on delete cascade,
  status text not null default 'awaiting_dispatch'
    check (status in ('awaiting_dispatch','preparing','ready','out_for_delivery','delivered','cancelled')),
  delivery_task_id uuid references public.service_requests(id) on delete restrict,
  assigned_courier_source text check (assigned_courier_source is null or assigned_courier_source in ('maaref_direct','marsoul_free','delivery_company')),
  tracking_reference text,
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);
alter table public.platform_deal_fulfillment enable row level security;
create policy platform_deal_fulfillment_buyer_read
on public.platform_deal_fulfillment for select to authenticated
using (
 private.is_platform_admin()
 or exists(select 1 from public.platform_deal_orders o
  where o.id=order_id and (o.buyer_user_id=(select auth.uid())
   or (o.buyer_organization_id is not null and
       private.has_org_role(o.buyer_organization_id,array['owner','admin','manager']))))
);
revoke all on public.platform_deal_fulfillment from anon, authenticated;
grant select on public.platform_deal_fulfillment to authenticated;

create or replace function public.create_maaref_deal_order_atomic_v2(
 p_deal_id uuid,
 p_idempotency_key uuid,
 p_buyer_type text,
 p_buyer_organization_id uuid,
 p_quantity integer,
 p_contact_name text,
 p_contact_phone text,
 p_delivery_address text,
 p_delivery_city text,
 p_delivery_latitude double precision default null,
 p_delivery_longitude double precision default null,
 p_order_note text default ''
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
 v_user uuid := (select auth.uid());
 v_deal public.platform_deals%rowtype;
 v_price numeric(12,2);
 v_order_id uuid;
 v_invoice_number text;
 v_org_type text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key is required'; end if;
 if p_buyer_type not in ('customer','restaurant') then raise exception 'Invalid buyer type'; end if;
 if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be positive'; end if;
 if length(btrim(coalesce(p_contact_name,''))) not between 2 and 120
   or length(btrim(coalesce(p_contact_phone,''))) not between 7 and 30
   or length(btrim(coalesce(p_delivery_address,''))) not between 5 and 500
   or length(btrim(coalesce(p_delivery_city,''))) not between 2 and 100 then
   raise exception 'Buyer contact and delivery details are incomplete';
 end if;
 if (p_delivery_latitude is null) <> (p_delivery_longitude is null)
   or (p_delivery_latitude is not null and (p_delivery_latitude not between -90 and 90
      or p_delivery_longitude not between -180 and 180)) then
   raise exception 'Invalid delivery coordinates';
 end if;

 if p_buyer_type='customer' then
   if p_buyer_organization_id is not null then raise exception 'Customer checkout cannot claim a restaurant account'; end if;
 else
   if p_buyer_organization_id is null
     or not private.has_org_role(p_buyer_organization_id,array['owner','admin','manager']) then
     raise exception 'Restaurant purchasing permission required' using errcode='42501';
   end if;
   select account_type into v_org_type from public.organizations where id=p_buyer_organization_id;
   if v_org_type is distinct from 'restaurant' then raise exception 'Only a restaurant business account can buy wholesale'; end if;
   if not exists(select 1 from public.platform_wholesale_buyers b
      where b.organization_id=p_buyer_organization_id and b.is_approved=true) then
     raise exception 'Restaurant wholesale purchasing is not approved'; end if;
 end if;

 select * into v_deal from public.platform_deals d
 where d.id=p_deal_id and d.status='active'
   and d.starts_at<=now() and d.ends_at>now()
 for update;
 if not found then
   -- A completed retry remains resolvable after the deal expires; the existing order is immutable.
   select * into v_deal from public.platform_deals d where d.id=p_deal_id;
 end if;

 select id into v_order_id from public.platform_deal_orders
 where buyer_user_id=v_user and idempotency_key=p_idempotency_key;
 if v_order_id is not null then
   if not exists(select 1 from public.platform_deal_orders o
     where o.id=v_order_id and o.deal_id=p_deal_id and o.buyer_type=p_buyer_type
       and o.buyer_organization_id is not distinct from p_buyer_organization_id
       and o.quantity=p_quantity and o.contact_name=btrim(p_contact_name)
       and o.contact_phone=btrim(p_contact_phone)
       and o.delivery_address=btrim(p_delivery_address)
       and o.delivery_city=btrim(p_delivery_city)
       and o.delivery_latitude is not distinct from p_delivery_latitude
       and o.delivery_longitude is not distinct from p_delivery_longitude
       and o.order_note=left(coalesce(p_order_note,''),1000)) then
     raise exception 'Idempotency key was already used with different deal order data';
   end if;
   return v_order_id;
 end if;

 if v_deal.id is null or v_deal.status<>'active' or v_deal.starts_at>now() or v_deal.ends_at<=now() then
   raise exception 'Maaref deal is expired or unavailable';
 end if;
 if p_quantity>v_deal.max_quantity_per_order then raise exception 'Quantity exceeds the order limit'; end if;
 if p_quantity<v_deal.minimum_order_quantity then raise exception 'Quantity is below the minimum order quantity'; end if;
 if v_deal.stock_quantity-v_deal.reserved_quantity-v_deal.sold_quantity < p_quantity then
   raise exception 'Insufficient Maaref stock'; end if;
 v_price:=case when p_buyer_type='restaurant' then v_deal.wholesale_price_egp else v_deal.customer_price_egp end;
 if v_price is null or v_price<=0 then raise exception 'Price is not configured for this buyer type'; end if;

 update public.platform_deals
 set reserved_quantity=reserved_quantity+p_quantity,updated_at=now()
 where id=p_deal_id;

 insert into public.platform_deal_orders(
  deal_id,buyer_user_id,buyer_type,buyer_organization_id,idempotency_key,
  quantity,unit_price_egp,total_egp,status,contact_name,contact_phone,
  delivery_address,delivery_city,delivery_latitude,delivery_longitude,order_note
 ) values (
  p_deal_id,v_user,p_buyer_type,p_buyer_organization_id,p_idempotency_key,
  p_quantity,v_price,v_price*p_quantity,'confirmed',
  btrim(p_contact_name),btrim(p_contact_phone),btrim(p_delivery_address),
  btrim(p_delivery_city),p_delivery_latitude,p_delivery_longitude,left(coalesce(p_order_note,''),1000)
 ) returning id into v_order_id;

 v_invoice_number:='MRF-'||to_char(now(),'YYYYMMDD')||'-'||upper(substr(replace(v_order_id::text,'-',''),1,10));
 insert into public.platform_deal_invoices(order_id,invoice_number,buyer_type,subtotal_egp,total_egp)
 values(v_order_id,v_invoice_number,p_buyer_type,v_price*p_quantity,v_price*p_quantity);
 insert into public.platform_deal_fulfillment(order_id,status,updated_by)
 values(v_order_id,'awaiting_dispatch',v_user);
 return v_order_id;
end;
$function$;
revoke all on function public.create_maaref_deal_order_atomic_v2(uuid,uuid,text,uuid,integer,text,text,text,text,double precision,double precision,text) from public,anon;
grant execute on function public.create_maaref_deal_order_atomic_v2(uuid,uuid,text,uuid,integer,text,text,text,text,double precision,double precision,text) to authenticated;

create or replace function public.admin_list_maaref_deal_orders_v1()
returns table(
 id uuid,deal_title text,buyer_type text,buyer_organization_id uuid,
 quantity integer,unit_price_egp numeric,total_egp numeric,status text,
 contact_name text,contact_phone text,delivery_address text,delivery_city text,
 created_at timestamptz,invoice_number text,fulfillment_status text
)
language plpgsql security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query
 select o.id,d.title,o.buyer_type,o.buyer_organization_id,o.quantity,
  o.unit_price_egp,o.total_egp,o.status,o.contact_name,o.contact_phone,
  o.delivery_address,o.delivery_city,o.created_at,i.invoice_number,f.status
 from public.platform_deal_orders o
 join public.platform_deals d on d.id=o.deal_id
 left join public.platform_deal_invoices i on i.order_id=o.id
 left join public.platform_deal_fulfillment f on f.order_id=o.id
 order by o.created_at desc limit 100;
end;
$function$;
revoke all on function public.admin_list_maaref_deal_orders_v1() from public,anon;
grant execute on function public.admin_list_maaref_deal_orders_v1() to authenticated;

create or replace function public.admin_update_maaref_deal_fulfillment_v2(
 p_order_id uuid,
 p_status text,
 p_delivery_task_id uuid default null,
 p_courier_source text default null,
 p_tracking_reference text default null
) returns void
language plpgsql security definer set search_path=''
as $function$
declare v_old text;
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if p_status not in ('preparing','ready','out_for_delivery','delivered','cancelled') then
  raise exception 'Invalid Maaref fulfillment status'; end if;
 if p_courier_source is not null and p_courier_source not in ('maaref_direct','marsoul_free','delivery_company') then
  raise exception 'Invalid courier source'; end if;
 if p_status='out_for_delivery' and (p_delivery_task_id is null or p_courier_source is null) then
  raise exception 'A linked Maaref delivery task and courier source are required before dispatch'; end if;
 select status into v_old from public.platform_deal_orders where id=p_order_id for update;
 if not found then raise exception 'Maaref order not found'; end if;
 if not (
   (v_old='confirmed' and p_status in ('preparing','cancelled'))
   or (v_old='preparing' and p_status in ('ready','cancelled'))
   or (v_old='ready' and p_status in ('out_for_delivery','cancelled'))
   or (v_old='out_for_delivery' and p_status in ('delivered','cancelled'))
   or (v_old=p_status)
 ) then raise exception 'Invalid Maaref order status transition'; end if;
 update public.platform_deal_orders set status=p_status,updated_at=now() where id=p_order_id;
 update public.platform_deal_fulfillment set status=p_status,
  delivery_task_id=coalesce(p_delivery_task_id,delivery_task_id),
  assigned_courier_source=coalesce(p_courier_source,assigned_courier_source),
  tracking_reference=coalesce(p_tracking_reference,tracking_reference),
  updated_by=(select auth.uid()),updated_at=now()
 where order_id=p_order_id;
 if p_status='cancelled' and v_old not in ('cancelled','delivered','refunded') then
  update public.platform_deals d set reserved_quantity=greatest(0,d.reserved_quantity-o.quantity),updated_at=now()
  from public.platform_deal_orders o where o.id=p_order_id and d.id=o.deal_id;
 end if;
 if p_status='delivered' and v_old<>'delivered' then
  update public.platform_deals d set reserved_quantity=greatest(0,d.reserved_quantity-o.quantity),
   sold_quantity=sold_quantity+o.quantity,updated_at=now()
  from public.platform_deal_orders o where o.id=p_order_id and d.id=o.deal_id;
 end if;
end;
$function$;
revoke all on function public.admin_update_maaref_deal_fulfillment_v2(uuid,text,uuid,text,text) from public,anon;
grant execute on function public.admin_update_maaref_deal_fulfillment_v2(uuid,text,uuid,text,text) to authenticated;

create or replace function public.platform_deal_server_now()
returns timestamptz language sql stable security invoker set search_path=''
as $function$ select now(); $function$;
revoke all on function public.platform_deal_server_now() from public;
grant execute on function public.platform_deal_server_now() to anon,authenticated;

commit;
