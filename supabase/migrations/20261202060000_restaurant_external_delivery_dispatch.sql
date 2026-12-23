-- Partner-aware routing for restaurant-originated external deliveries.
create table if not exists public.restaurant_external_delivery_dispatch (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  delivery_organization_id uuid not null references public.organizations(id) on delete cascade,
  partner_priority integer not null default 1 check (partner_priority between 1 and 20),
  status text not null default 'pending'
    check (status in ('pending','accepted','rejected','cancelled')),
  offer_id uuid references public.offers(id) on delete set null,
  responded_by uuid references auth.users(id) on delete set null,
  responded_at timestamptz,
  response_notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(delivery_request_id, delivery_organization_id)
);
create index if not exists restaurant_external_dispatch_company_idx
  on public.restaurant_external_delivery_dispatch(delivery_organization_id,status,created_at desc);
create index if not exists restaurant_external_dispatch_request_idx
  on public.restaurant_external_delivery_dispatch(delivery_request_id,status);

alter table public.restaurant_external_delivery_dispatch enable row level security;
revoke all on public.restaurant_external_delivery_dispatch from public, anon, authenticated;

create or replace function public.enqueue_restaurant_external_delivery_partners()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.request_type <> 'delivery'
     or new.title not like 'طلب توصيل خارجي:%'
     or not exists (
       select 1 from public.organizations o
       where o.id=new.organization_id and o.account_type='restaurant'
     ) then
    return new;
  end if;

  insert into public.restaurant_external_delivery_dispatch(
    delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority
  )
  select new.id,p.restaurant_organization_id,p.delivery_organization_id,p.priority
  from public.restaurant_delivery_partners p
  join public.organizations d on d.id=p.delivery_organization_id
    and d.account_type='delivery_company' and d.is_listed=true
  where p.restaurant_organization_id=new.organization_id and p.is_active=true
  order by p.priority,p.created_at
  on conflict(delivery_request_id,delivery_organization_id) do nothing;
  return new;
end;
$$;

drop trigger if exists enqueue_restaurant_external_delivery_partners on public.service_requests;
create trigger enqueue_restaurant_external_delivery_partners
after insert on public.service_requests
for each row execute function public.enqueue_restaurant_external_delivery_partners();
revoke all on function public.enqueue_restaurant_external_delivery_partners() from public,anon,authenticated;

create or replace function public.list_external_delivery_partner_requests(p_organization_id uuid)
returns table(
  delivery_request_id uuid,
  dispatch_id uuid,
  restaurant_organization_id uuid,
  restaurant_name text,
  request_title text,
  request_city text,
  request_details text,
  pickup_address text,
  pickup_latitude double precision,
  pickup_longitude double precision,
  dropoff_address text,
  dropoff_latitude double precision,
  dropoff_longitude double precision,
  ready_at timestamptz,
  partner_priority integer,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.has_org_role(p_organization_id,array['owner','admin','manager'])
     or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
    raise exception 'Delivery company manager access required' using errcode='42501';
  end if;
  return query
  select d.delivery_request_id,d.id,d.restaurant_organization_id,rorg.name,
    r.title,r.city,r.details,pl.pickup_address,pl.pickup_latitude,pl.pickup_longitude,
    h.dropoff_address,h.dropoff_latitude,h.dropoff_longitude,pl.ready_at,d.partner_priority,d.created_at
  from public.restaurant_external_delivery_dispatch d
  join public.service_requests r on r.id=d.delivery_request_id and r.status not in ('cancelled','completed')
  join public.organizations rorg on rorg.id=d.restaurant_organization_id
  join public.delivery_request_pickup_locations pl on pl.delivery_request_id=d.delivery_request_id
  join public.delivery_handoff_details h on h.request_id=d.delivery_request_id
  where d.delivery_organization_id=p_organization_id and d.status='pending'
    and not exists(select 1 from public.restaurant_external_delivery_dispatch x
      where x.delivery_request_id=d.delivery_request_id and x.status='accepted')
  order by d.partner_priority,d.created_at
  limit 100;
end;
$$;

create or replace function public.respond_external_delivery_request(
  p_delivery_request_id uuid,
  p_organization_id uuid,
  p_accept boolean,
  p_response_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_dispatch public.restaurant_external_delivery_dispatch%rowtype;
  v_quote public.delivery_route_quotes%rowtype;
  v_offer_id uuid;
  v_user uuid := (select auth.uid());
begin
  if v_user is null
     or not private.has_org_role(p_organization_id,array['owner','admin','manager'])
     or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
    raise exception 'Delivery company manager access required' using errcode='42501';
  end if;

  perform 1 from public.service_requests
    where id=p_delivery_request_id and request_type='delivery'
    for update;
  if not found then raise exception 'Delivery request not found'; end if;

  select * into v_dispatch
  from public.restaurant_external_delivery_dispatch
  where delivery_request_id=p_delivery_request_id
    and delivery_organization_id=p_organization_id
  for update;
  if v_dispatch.id is null then raise exception 'This restaurant has not assigned the request to your company'; end if;
  if v_dispatch.status <> 'pending' then
    return jsonb_build_object('state',v_dispatch.status,'offer_id',v_dispatch.offer_id);
  end if;
  if exists(select 1 from public.restaurant_external_delivery_dispatch
    where delivery_request_id=p_delivery_request_id and status='accepted') then
    update public.restaurant_external_delivery_dispatch
      set status='cancelled',updated_at=now()
      where id=v_dispatch.id and status='pending';
    return jsonb_build_object('state','already_accepted_by_another_company');
  end if;

  if not p_accept then
    update public.restaurant_external_delivery_dispatch
      set status='rejected',responded_by=v_user,responded_at=now(),
          response_notes=nullif(left(trim(coalesce(p_response_notes,'')),1000),''),updated_at=now()
      where id=v_dispatch.id;
    return jsonb_build_object('state','rejected');
  end if;

  select * into v_quote from public.delivery_route_quotes
  where delivery_request_id=p_delivery_request_id
    and organization_id=p_organization_id
    and quote_expires_at>now()
  order by quote_created_at desc limit 1;
  if v_quote.id is null then
    raise exception 'Calculate a valid company route quote before accepting this delivery';
  end if;

  insert into public.offers(
    request_id,provider_organization_id,created_by,price,details,status,delivery_route_quote_id
  ) values(
    p_delivery_request_id,p_organization_id,v_user,v_quote.delivery_fee_egp,
    'قبول شركة التوصيل لطلب خارجي من المطعم. '||
      coalesce(nullif(left(trim(coalesce(p_response_notes,'')),800),''),''),
    'accepted',v_quote.id
  ) returning id into v_offer_id;

  update public.restaurant_external_delivery_dispatch
    set status='accepted',offer_id=v_offer_id,responded_by=v_user,
        responded_at=now(),response_notes=nullif(left(trim(coalesce(p_response_notes,'')),1000),''),
        updated_at=now()
    where id=v_dispatch.id;

  update public.restaurant_external_delivery_dispatch
    set status='cancelled',updated_at=now()
    where delivery_request_id=p_delivery_request_id and id<>v_dispatch.id and status='pending';

  return jsonb_build_object('state','accepted','offer_id',v_offer_id,'delivery_fee_egp',v_quote.delivery_fee_egp);
end;
$$;

create or replace function public.list_restaurant_external_delivery_status(p_delivery_request_id uuid)
returns table(
  delivery_organization_id uuid,
  company_name text,
  partner_priority integer,
  status text,
  responded_at timestamptz,
  response_notes text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_restaurant uuid;
begin
  select organization_id into v_restaurant from public.service_requests
  where id=p_delivery_request_id and request_type='delivery';
  if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;
  return query
  select d.delivery_organization_id,o.name,d.partner_priority,d.status,d.responded_at,d.response_notes
  from public.restaurant_external_delivery_dispatch d
  join public.organizations o on o.id=d.delivery_organization_id
  where d.delivery_request_id=p_delivery_request_id
  order by d.partner_priority;
end;
$$;

revoke all on function public.list_external_delivery_partner_requests(uuid) from public,anon;
revoke all on function public.respond_external_delivery_request(uuid,uuid,boolean,text) from public,anon;
revoke all on function public.list_restaurant_external_delivery_status(uuid) from public,anon;
grant execute on function public.list_external_delivery_partner_requests(uuid) to authenticated;
grant execute on function public.respond_external_delivery_request(uuid,uuid,boolean,text) to authenticated;
grant execute on function public.list_restaurant_external_delivery_status(uuid) to authenticated;
