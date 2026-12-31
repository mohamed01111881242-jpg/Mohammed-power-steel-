-- Maaref platform-owned deals with multi-restaurant execution offers.
-- Feature branch only. Never apply to production before full staging migration/RLS tests.
begin;

create table if not exists public.platform_deals (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(btrim(title)) between 3 and 140),
  description text not null default '' check (char_length(description) <= 2000),
  deal_type text not null default 'meal_bundle'
    check (deal_type in ('meal_bundle','bulk_goods','service_bundle')),
  components jsonb not null default '[]'::jsonb
    check (case when jsonb_typeof(components) = 'array' then jsonb_array_length(components) between 1 and 30 else false end),
  original_price_egp numeric(12,2) check (original_price_egp is null or original_price_egp >= 0),
  customer_price_egp numeric(12,2) not null check (customer_price_egp > 0),
  restaurant_target_price_egp numeric(12,2) check (restaurant_target_price_egp is null or restaurant_target_price_egp > 0),
  wholesale_unit_price_egp numeric(12,2) check (wholesale_unit_price_egp is null or wholesale_unit_price_egp > 0),
  minimum_order_quantity integer not null default 1 check (minimum_order_quantity between 1 and 100000),
  quantity_unit text not null default 'وجبة' check (char_length(btrim(quantity_unit)) between 1 and 30),
  quantity_limit integer check (quantity_limit is null or quantity_limit > 0),
  starts_at timestamptz not null default now(),
  duration_hours integer not null default 48 check (duration_hours between 1 and 720),
  ends_at timestamptz not null,
  status text not null default 'draft'
    check (status in ('draft','pending','active','paused','rejected')),
  image_url text check (image_url is null or image_url ~ '^https://'),
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);


create or replace function private.set_platform_deal_expiry()
returns trigger
language plpgsql security invoker set search_path = ''
as $function$
begin
  if new.duration_hours not between 1 and 720 then
    raise exception 'Deal duration must be between 1 and 720 hours';
  end if;
  new.ends_at := new.starts_at + (new.duration_hours * 3600) * interval '1 second';
  return new;
end;
$function$;

drop trigger if exists platform_deals_set_expiry on public.platform_deals;
create trigger platform_deals_set_expiry
before insert or update of starts_at, duration_hours on public.platform_deals
for each row execute function private.set_platform_deal_expiry();

create index if not exists platform_deals_customer_live_idx
  on public.platform_deals(status, starts_at, ends_at desc)
  where status = 'active';

create table if not exists public.platform_deal_participations (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.platform_deals(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  proposed_execution_price_egp numeric(12,2) not null check (proposed_execution_price_egp > 0),
  note text not null default '' check (char_length(note) <= 1000),
  status text not null default 'submitted'
    check (status in ('submitted','approved','rejected','withdrawn')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_deal_participations_deal_org_unique unique (deal_id, organization_id)
);

create index if not exists platform_deal_participations_org_idx
  on public.platform_deal_participations(organization_id, status, created_at desc);
create index if not exists platform_deal_participations_deal_idx
  on public.platform_deal_participations(deal_id, status);

alter table public.platform_deals enable row level security;
alter table public.platform_deal_participations enable row level security;

drop policy if exists platform_deals_customer_live_read on public.platform_deals;
create policy platform_deals_customer_live_read
on public.platform_deals for select to anon, authenticated
using (status = 'active' and starts_at <= now() and ends_at > now());

drop policy if exists platform_deals_admin_all on public.platform_deals;
create policy platform_deals_admin_all
on public.platform_deals for all to authenticated
using (private.is_platform_admin())
with check (private.is_platform_admin());

drop policy if exists platform_deal_participations_restaurant_read on public.platform_deal_participations;
create policy platform_deal_participations_restaurant_read
on public.platform_deal_participations for select to authenticated
using (
  private.is_platform_admin()
  or private.has_org_role(organization_id, array['owner','admin','manager'])
);

drop policy if exists platform_deal_participations_admin_manage on public.platform_deal_participations;
create policy platform_deal_participations_admin_manage
on public.platform_deal_participations for all to authenticated
using (private.is_platform_admin())
with check (private.is_platform_admin());

drop policy if exists platform_deal_participations_customer_approved_read on public.platform_deal_participations;
create policy platform_deal_participations_customer_approved_read
on public.platform_deal_participations for select to anon, authenticated
using (
  status = 'approved'
  and exists (
    select 1 from public.platform_deals d
    where d.id = deal_id and d.status = 'active'
      and d.starts_at <= now() and d.ends_at > now()
  )
);

revoke all on public.platform_deals from anon, authenticated;
grant select on public.platform_deals to anon, authenticated;
grant insert, update, delete on public.platform_deals to authenticated;
revoke all on public.platform_deal_participations from anon, authenticated;
grant select on public.platform_deal_participations to anon, authenticated;
grant update on public.platform_deal_participations to authenticated;

create or replace function public.submit_platform_deal_participation(
  p_deal_id uuid,
  p_organization_id uuid,
  p_proposed_execution_price_egp numeric,
  p_note text default ''
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required'; end if;
  if not private.has_org_role(p_organization_id, array['owner','admin','manager']) then
    raise exception 'Restaurant management permission required';
  end if;
  if not exists (
    select 1 from public.organizations o
    where o.id = p_organization_id and o.account_type = 'restaurant'
  ) then raise exception 'Only restaurants can participate in meal deals'; end if;
  if p_proposed_execution_price_egp is null or p_proposed_execution_price_egp <= 0 then
    raise exception 'A positive execution price is required';
  end if;
  if not exists (
    select 1 from public.platform_deals d
    where d.id = p_deal_id and d.status = 'active'
      and d.starts_at <= now() and d.ends_at > now()
      and d.deal_type='meal_bundle'
  ) then raise exception 'This Maaref meal deal is not accepting restaurant partners'; end if;

  insert into public.platform_deal_participations(
    deal_id, organization_id, proposed_execution_price_egp, note, status, reviewed_by, reviewed_at
  ) values (
    p_deal_id, p_organization_id, p_proposed_execution_price_egp, left(coalesce(p_note,''),1000),
    'submitted', null, null
  )
  on conflict (deal_id, organization_id) do update
    set proposed_execution_price_egp = excluded.proposed_execution_price_egp,
        note = excluded.note, status = 'submitted', reviewed_by = null,
        reviewed_at = null, updated_at = now()
  returning id into v_id;
  return v_id;
end;
$$;

revoke all on function public.submit_platform_deal_participation(uuid,uuid,numeric,text) from public, anon;
grant execute on function public.submit_platform_deal_participation(uuid,uuid,numeric,text) to authenticated;

create or replace function public.platform_deal_server_now()
returns timestamptz
language sql stable security invoker set search_path = ''
as $function$ select now(); $function$;
revoke all on function public.platform_deal_server_now() from public;
grant execute on function public.platform_deal_server_now() to anon, authenticated;

create or replace function public.admin_review_platform_deal_participation(
 p_participation_id uuid,
 p_status text
) returns void
language plpgsql security definer set search_path = ''
as $function$
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if p_status not in ('approved','rejected') then
  raise exception 'Invalid participation review status';
 end if;
 update public.platform_deal_participations
 set status=p_status, reviewed_by=(select auth.uid()), reviewed_at=now(), updated_at=now()
 where id=p_participation_id and status='submitted';
 if not found then raise exception 'Participation is no longer awaiting review'; end if;
end;
$function$;
revoke all on function public.admin_review_platform_deal_participation(uuid,text) from public, anon;
grant execute on function public.admin_review_platform_deal_participation(uuid,text) to authenticated;


-- Link an accepted Maaref meal deal to the real food order and its courier child request.
create table if not exists public.platform_deal_orders (
  request_id uuid primary key references public.service_requests(id) on delete cascade,
  deal_id uuid not null references public.platform_deals(id) on delete restrict,
  participation_id uuid not null references public.platform_deal_participations(id) on delete restrict,
  restaurant_organization_id uuid not null references public.organizations(id) on delete restrict,
  customer_price_egp numeric(12,2) not null check (customer_price_egp > 0),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists platform_deal_orders_deal_idx
  on public.platform_deal_orders(deal_id, created_at desc);
alter table public.platform_deal_orders enable row level security;
drop policy if exists platform_deal_orders_parties_read on public.platform_deal_orders;
create policy platform_deal_orders_parties_read
on public.platform_deal_orders for select to authenticated
using (
  private.is_platform_admin()
  or exists (
    select 1 from public.service_requests r
    where r.id=request_id and r.created_by=(select auth.uid())
  )
  or private.has_org_role(restaurant_organization_id,array['owner','admin','manager'])
);
revoke all on public.platform_deal_orders from anon, authenticated;
grant select on public.platform_deal_orders to authenticated;

create or replace function public.create_food_order_from_platform_deal_atomic_v1(
 p_platform_deal_id uuid,
 p_idempotency_key uuid,
 p_customer_organization_id uuid,
 p_restaurant_organization_id uuid,
 p_contact_name text,
 p_contact_phone text,
 p_dropoff_address text,
 p_dropoff_latitude double precision,
 p_dropoff_longitude double precision,
 p_dropoff_city text,
 p_items jsonb,
 p_order_note text default null
) returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
 v_deal record;
 v_participation_id uuid;
 v_item jsonb;
 v_menu_name text;
 v_expected_names text[];
 v_selected_names text[] := array[]::text[];
 v_request_id uuid;
 v_total numeric(12,2);
 v_existing_deal_id uuid;
 v_note text;
begin
 if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
 if jsonb_typeof(p_items) is distinct from 'array' then
  raise exception 'Deal order items must be an array';
 end if;

 select d.id,d.title,d.components,d.customer_price_egp,d.minimum_order_quantity,d.deal_type
 into v_deal
 from public.platform_deals d
 where d.id=p_platform_deal_id and d.status='active'
   and d.starts_at<=now() and d.ends_at>now()
 for share;
 if v_deal.id is null then raise exception 'This Maaref deal has expired or is unavailable'; end if;
 if v_deal.deal_type<>'meal_bundle' then
  raise exception 'This deal type is not a restaurant meal bundle';
 end if;
 if v_deal.minimum_order_quantity not between 1 and 50 then
  raise exception 'This meal deal minimum quantity exceeds the supported order limit';
 end if;
 select p.id into v_participation_id
 from public.platform_deal_participations p
 where p.deal_id=p_platform_deal_id
   and p.organization_id=p_restaurant_organization_id
   and p.status='approved'
 for share;
 if v_participation_id is null then
  raise exception 'The selected restaurant is not approved for this Maaref deal';
 end if;
 if jsonb_array_length(p_items)<>jsonb_array_length(v_deal.components) then
  raise exception 'Select every deal component exactly once from the restaurant menu';
 end if;

 for v_item in select value from jsonb_array_elements(p_items)
 loop
  if jsonb_typeof(v_item) is distinct from 'object'
     or char_length(coalesce(v_item->>'menu_item_id',''))<>36
     or not (coalesce(v_item->>'menu_item_id','') ~* '^[0-9a-f-]+')
     or case
       when char_length(coalesce(v_item->>'quantity','')) between 1 and 2
        and coalesce(v_item->>'quantity','') ~ '^[0-9]+'
       then (v_item->>'quantity')::integer<>v_deal.minimum_order_quantity
       else true
     end
     or coalesce(v_item->>'variant_name','السعر الأساسي')<>'السعر الأساسي'
     or jsonb_typeof(coalesce(v_item->'addons','[]'::jsonb)) is distinct from 'array'
     or jsonb_array_length(coalesce(v_item->'addons','[]'::jsonb))<>0 then
    raise exception 'Deal bundle requires each component at its minimum quantity, without variants or add-ons';
  end if;
  select m.name into v_menu_name
  from public.restaurant_menu_items m
  where m.id=(v_item->>'menu_item_id')::uuid
    and m.organization_id=p_restaurant_organization_id
    and m.is_available=true
    and case when jsonb_typeof(coalesce(m.price_options,'[]'::jsonb))='array' then jsonb_array_length(coalesce(m.price_options,'[]'::jsonb))=0 else false end
  for share;
  if v_menu_name is null then
   raise exception 'A deal component is not available in the selected restaurant menu';
  end if;
  v_selected_names:=array_append(v_selected_names,v_menu_name);
 end loop;

 select array_agg(component_name order by component_name)
 into v_expected_names
 from (
  select case when jsonb_typeof(x.value)='object' then x.value->>'name' else x.value #>> '{}' end as component_name
  from jsonb_array_elements(v_deal.components) x(value)
 ) components;
 v_selected_names := (select array_agg(n order by n) from unnest(v_selected_names) as selected(n));
 if v_selected_names is distinct from v_expected_names then
  raise exception 'The selected menu items do not match the published Maaref deal components';
 end if;

 v_note:=left('صفقة معارف: '||v_deal.title||E'\n'||coalesce(p_order_note,''),1000);
 v_request_id:=public.create_food_order_atomic_v2(
  p_idempotency_key,p_customer_organization_id,p_restaurant_organization_id,
  p_contact_name,p_contact_phone,p_dropoff_address,p_dropoff_latitude,
  p_dropoff_longitude,p_dropoff_city,p_items,v_note
 );
 select coalesce(sum(i.line_total_egp),0)::numeric(12,2) into v_total
 from public.restaurant_order_items i where i.request_id=v_request_id;
 if v_total<>(v_deal.customer_price_egp*v_deal.minimum_order_quantity) then
  raise exception 'The selected menu total (%) does not match the required bundle total (%)',
    v_total,(v_deal.customer_price_egp*v_deal.minimum_order_quantity);
 end if;

 insert into public.platform_deal_orders(
  request_id,deal_id,participation_id,restaurant_organization_id,customer_price_egp,created_by
 ) values (
  v_request_id,p_platform_deal_id,v_participation_id,p_restaurant_organization_id,
  v_total,(select auth.uid())
 ) on conflict (request_id) do nothing;

 select deal_id into v_existing_deal_id
 from public.platform_deal_orders where request_id=v_request_id;
 if v_existing_deal_id is distinct from p_platform_deal_id then
  raise exception 'This food order is already linked to a different platform deal';
 end if;

 update public.service_requests
 set title=case when title like '[صفقة معارف]%' then title else left('[صفقة معارف] '||title,200) end,
     details=case when details like 'صفقة معارف:%' then details else left(v_note,1000) end,
     updated_at=now()
 where id=v_request_id;

 update public.service_requests
 set title=case when title like '[صفقة معارف]%' then title else left('[صفقة معارف] '||title,200) end,
     details=case when details like 'صفقة معارف:%' then details else left(v_note||E'\n'||coalesce(details,''),1000) end,
     updated_at=now()
 where parent_request_id=v_request_id and request_type='delivery';

 return v_request_id;
end;
$function$;
revoke all on function public.create_food_order_from_platform_deal_atomic_v1(uuid,uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public, anon;
grant execute on function public.create_food_order_from_platform_deal_atomic_v1(uuid,uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;

commit;
