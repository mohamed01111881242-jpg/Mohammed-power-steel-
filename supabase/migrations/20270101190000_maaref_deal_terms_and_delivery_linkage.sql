-- Maaref deal terms and delivery linkage hardening.
-- Customers and restaurants are buyers of the same Maaref-owned offer, with identical price/terms.
-- Delivery tasks are explicitly linked to one deal order before dispatch.
begin;

alter table public.service_requests
 add column if not exists platform_deal_order_id uuid
 references public.platform_deal_orders(id) on delete restrict;

create unique index if not exists service_requests_platform_deal_order_unique
 on public.service_requests(platform_deal_order_id)
 where platform_deal_order_id is not null;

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
  or not exists(select 1 from public.platform_wholesale_buyers b where b.organization_id=p_buyer_organization_id and b.is_approved)
 then
  raise exception 'Restaurant buyer permission required' using errcode='42501';
 end if;
 return query
 select d.id,d.title,d.description,d.deal_type,d.components,d.customer_price_egp,
  d.minimum_order_quantity,d.max_quantity_per_order,d.quantity_unit,d.starts_at,d.ends_at,
  d.image_url,d.stock_quantity,d.reserved_quantity,d.sold_quantity,d.fulfillment_notes
 from public.platform_deals d
 where d.status='active' and d.starts_at<=now() and d.ends_at>now()
 order by d.ends_at asc;
end;
$function$;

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
   if not exists(select 1 from public.platform_wholesale_buyers b where b.organization_id=p_buyer_organization_id and b.is_approved) then
     raise exception 'Restaurant wholesale purchasing is not approved' using errcode='42501';
   end if;
   -- Restaurants and customers buy the same Maaref offer on identical terms.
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
 v_price:=v_deal.customer_price_egp;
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
 if p_status='out_for_delivery' then
  if not exists (
   select 1 from public.service_requests r
   where r.id=p_delivery_task_id
     and r.request_type='delivery'
     and (r.platform_deal_order_id is null or r.platform_deal_order_id=p_order_id)
  ) then
   raise exception 'Delivery task must be a valid, unlinked delivery request';
  end if;
  if exists(select 1 from public.service_requests r
    where r.platform_deal_order_id=p_order_id and r.id<>p_delivery_task_id) then
   raise exception 'Maaref order is already linked to another delivery task';
  end if;
 end if;
 if not (
   (v_old='confirmed' and p_status in ('preparing','cancelled'))
   or (v_old='preparing' and p_status in ('ready','cancelled'))
   or (v_old='ready' and p_status in ('out_for_delivery','cancelled'))
   or (v_old='out_for_delivery' and p_status in ('delivered','cancelled'))
   or (v_old=p_status)
 ) then raise exception 'Invalid Maaref order status transition'; end if;
 if p_status='out_for_delivery' then
  update public.service_requests set platform_deal_order_id=p_order_id
  where id=p_delivery_task_id
    and (platform_deal_order_id is null or platform_deal_order_id=p_order_id);
  if not found then raise exception 'Could not atomically link the delivery task to the Maaref order'; end if;
 end if;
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

commit;
