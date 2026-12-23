-- Hybrid delivery dispatch: company-controlled courier assignment, bounded workload,
-- courier acceptance and pickup-gated disclosure of customer handoff details.

create table if not exists public.delivery_courier_presence (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  is_available boolean not null default false,
  current_latitude double precision,
  current_longitude double precision,
  current_city text,
  last_seen_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (organization_id, user_id),
  check (current_latitude is null or current_latitude between -90 and 90),
  check (current_longitude is null or current_longitude between -180 and 180)
);
alter table public.delivery_courier_presence enable row level security;
revoke all on public.delivery_courier_presence from public, anon, authenticated;

create table if not exists public.delivery_courier_assignments (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null unique references public.service_requests(id) on delete cascade,
  provider_organization_id uuid not null references public.organizations(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  assigned_by uuid not null references auth.users(id),
  status text not null default 'offered'
    check (status in ('offered','accepted','declined','heading_to_pickup','picked_up','heading_to_customer','delivered','failed')),
  offered_at timestamptz not null default now(),
  responded_at timestamptz,
  picked_up_at timestamptz,
  delivered_at timestamptz,
  updated_at timestamptz not null default now()
);
create index if not exists delivery_assignments_courier_active_idx
  on public.delivery_courier_assignments(courier_user_id,status)
  where status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');
create index if not exists delivery_assignments_org_status_idx
  on public.delivery_courier_assignments(provider_organization_id,status);
alter table public.delivery_courier_assignments enable row level security;
revoke all on public.delivery_courier_assignments from public, anon, authenticated;

create table if not exists public.delivery_assignment_events (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references public.delivery_courier_assignments(id) on delete cascade,
  actor_user_id uuid references auth.users(id) on delete set null,
  event_type text not null,
  event_details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
alter table public.delivery_assignment_events enable row level security;
revoke all on public.delivery_assignment_events from public, anon, authenticated;

-- Safe team listing: only managers of the accepted delivery company can see its courier roster.
create or replace function public.list_delivery_couriers(p_delivery_request_id uuid)
returns table(
  user_id uuid, email text, member_role text, is_available boolean,
  current_latitude double precision, current_longitude double precision,
  current_city text, active_task_count integer, last_seen_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_org uuid;
begin
  select o.provider_organization_id into v_org
  from public.offers o
  join public.organizations org on org.id=o.provider_organization_id and org.account_type='delivery_company'
  where o.request_id=p_delivery_request_id and o.status='accepted';
  if v_org is null or not private.has_org_role(v_org,array['owner','admin','manager']) then
    raise exception 'Delivery company manager access required' using errcode='42501';
  end if;
  return query
  select m.user_id, u.email::text, m.member_role,
    coalesce(p.is_available,false),
    p.current_latitude,p.current_longitude,p.current_city,
    (select count(*)::integer from public.delivery_courier_assignments a
      where a.courier_user_id=m.user_id
        and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
    p.last_seen_at
  from public.memberships m
  join auth.users u on u.id=m.user_id
  left join public.delivery_courier_presence p
    on p.organization_id=m.organization_id and p.user_id=m.user_id
  where m.organization_id=v_org
  order by
    case when coalesce(p.is_available,false) and p.last_seen_at > now()-interval '3 minutes' then 0 else 1 end,
    (select count(*) from public.delivery_courier_assignments a
      where a.courier_user_id=m.user_id
        and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
    p.last_seen_at desc nulls last;
end;
$$;


create or replace function public.get_delivery_assignment_status(p_delivery_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_org uuid; v_result jsonb;
begin
  select o.provider_organization_id into v_org
  from public.offers o
  join public.organizations org on org.id=o.provider_organization_id and org.account_type='delivery_company'
  where o.request_id=p_delivery_request_id and o.status='accepted';
  if v_org is null or not private.has_org_role(v_org,array['owner','admin','manager']) then
    raise exception 'Delivery company manager access required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'assignment_id',a.id,'courier_user_id',a.courier_user_id,'courier_email',u.email,
    'status',a.status,'offered_at',a.offered_at,'updated_at',a.updated_at
  ) into v_result
  from public.delivery_courier_assignments a
  join auth.users u on u.id=a.courier_user_id
  where a.delivery_request_id=p_delivery_request_id
    and a.provider_organization_id=v_org;
  return coalesce(v_result,'{}'::jsonb);
end;
$$;

create or replace function public.update_courier_presence(
  p_organization_id uuid, p_is_available boolean,
  p_latitude double precision default null, p_longitude double precision default null,
  p_city text default null
)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if (select auth.uid()) is null
     or not private.is_org_member(p_organization_id)
     or not exists(select 1 from public.organizations o where o.id=p_organization_id and o.account_type='delivery_company') then
    raise exception 'Delivery company membership required' using errcode='42501';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    if p_latitude is not null or p_longitude is not null then
      raise exception 'Invalid courier coordinates';
    end if;
  end if;
  insert into public.delivery_courier_presence(
    organization_id,user_id,is_available,current_latitude,current_longitude,current_city,last_seen_at,updated_at
  ) values (
    p_organization_id,(select auth.uid()),p_is_available,p_latitude,p_longitude,nullif(trim(p_city),''),now(),now()
  )
  on conflict (organization_id,user_id) do update set
    is_available=excluded.is_available,
    current_latitude=coalesce(excluded.current_latitude,public.delivery_courier_presence.current_latitude),
    current_longitude=coalesce(excluded.current_longitude,public.delivery_courier_presence.current_longitude),
    current_city=coalesce(excluded.current_city,public.delivery_courier_presence.current_city),
    last_seen_at=now(),updated_at=now();
end;
$$;

create or replace function public.assign_delivery_courier(
  p_delivery_request_id uuid, p_courier_user_id uuid
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_org uuid; v_assignment uuid; v_active integer;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required'; end if;
  perform 1 from public.service_requests r
    where r.id=p_delivery_request_id and r.request_type='delivery' for update;
  if not found then raise exception 'Delivery request not found'; end if;
  select o.provider_organization_id into v_org
  from public.offers o join public.organizations org
    on org.id=o.provider_organization_id and org.account_type='delivery_company'
  where o.request_id=p_delivery_request_id and o.status='accepted';
  if v_org is null or not private.has_org_role(v_org,array['owner','admin','manager']) then
    raise exception 'Only the accepted delivery company manager can assign a courier' using errcode='42501';
  end if;
  -- Lock the courier's membership row so simultaneous company assignments
  -- cannot race past the two-active-task limit.
  perform 1 from public.memberships m
    where m.organization_id=v_org and m.user_id=p_courier_user_id for update;
  if not found then
    raise exception 'Courier must be a member of this delivery company';
  end if;
  select count(*)::integer into v_active
  from public.delivery_courier_assignments a
  where a.courier_user_id=p_courier_user_id
    and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
    and a.delivery_request_id<>p_delivery_request_id;
  if v_active >= 2 then raise exception 'Courier already has the maximum of two active tasks'; end if;
  if exists(select 1 from public.delivery_courier_assignments a
      where a.delivery_request_id=p_delivery_request_id
        and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
    raise exception 'This delivery already has an active or completed courier assignment';
  end if;
  insert into public.delivery_courier_assignments(
    delivery_request_id,provider_organization_id,courier_user_id,assigned_by,status,
    offered_at,responded_at,picked_up_at,delivered_at,updated_at
  ) values (
    p_delivery_request_id,v_org,p_courier_user_id,(select auth.uid()),'offered',now(),null,null,null,now()
  )
  on conflict(delivery_request_id) do update set
    provider_organization_id=excluded.provider_organization_id,
    courier_user_id=excluded.courier_user_id,
    assigned_by=excluded.assigned_by,status='offered',
    offered_at=now(),responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now()
  returning id into v_assignment;
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type,event_details)
  values(v_assignment,(select auth.uid()),'assigned',jsonb_build_object('courier_user_id',p_courier_user_id));
  return v_assignment;
end;
$$;

create or replace function public.list_my_delivery_tasks()
returns table(
  assignment_id uuid, delivery_request_id uuid, request_title text,
  request_details text, request_city text, assignment_status text,
  offered_at timestamptz, provider_organization_id uuid, provider_name text
)
language sql stable security definer set search_path = ''
as $$
  select a.id,a.delivery_request_id,r.title,r.details,r.city,a.status,a.offered_at,
    a.provider_organization_id,o.name
  from public.delivery_courier_assignments a
  join public.service_requests r on r.id=a.delivery_request_id
  join public.organizations o on o.id=a.provider_organization_id
  where a.courier_user_id=(select auth.uid())
    and (a.status<>'offered' or a.offered_at>now()-interval '45 seconds')
  order by a.offered_at desc
  limit 50;
$$;

create or replace function public.respond_to_delivery_assignment(
  p_assignment_id uuid, p_decision text
)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_org uuid; v_status text; v_courier uuid; v_active integer;
begin
  if p_decision not in ('accepted','declined') then raise exception 'Invalid courier decision'; end if;
  select provider_organization_id,status,courier_user_id
    into v_org,v_status,v_courier
  from public.delivery_courier_assignments where id=p_assignment_id for update;
  if v_courier is distinct from (select auth.uid()) then
    raise exception 'Only the assigned courier can respond' using errcode='42501';
  end if;
  -- Serialize acceptances for this courier so concurrent tabs cannot exceed two active tasks.
  perform 1 from public.memberships
    where organization_id=v_org and user_id=(select auth.uid()) for update;
  if v_status<>'offered' then raise exception 'This assignment is no longer awaiting a response'; end if;
  if now() > (select offered_at+interval '45 seconds' from public.delivery_courier_assignments where id=p_assignment_id) then
    update public.delivery_courier_assignments set status='declined',responded_at=now(),updated_at=now() where id=p_assignment_id;
    insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type)
    values(p_assignment_id,(select auth.uid()),'expired');
    -- Do not raise here: an exception would roll back the expiry update and event.
    return;
  end if;
  if p_decision='accepted' then
    select count(*)::integer into v_active from public.delivery_courier_assignments
    where courier_user_id=(select auth.uid())
      and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
      and id<>p_assignment_id;
    if v_active>=2 then raise exception 'You already have two active delivery tasks'; end if;
  end if;
  update public.delivery_courier_assignments set status=p_decision,responded_at=now(),updated_at=now()
  where id=p_assignment_id;
  if p_decision='accepted' then
    update public.delivery_courier_presence set is_available=(v_active+1<2),updated_at=now()
    where organization_id=v_org and user_id=(select auth.uid());
  end if;
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type)
  values(p_assignment_id,(select auth.uid()),p_decision);
end;
$$;

create or replace function public.update_delivery_assignment_status(
  p_assignment_id uuid, p_new_status text
)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_status text; v_courier uuid;
begin
  if p_new_status not in ('heading_to_pickup','picked_up','heading_to_customer','delivered','failed') then
    raise exception 'Invalid delivery status';
  end if;
  select status,courier_user_id into v_status,v_courier
  from public.delivery_courier_assignments where id=p_assignment_id for update;
  if v_courier is distinct from (select auth.uid()) then
    raise exception 'Only the assigned courier can update this delivery' using errcode='42501';
  end if;
  if not (
    (v_status='accepted' and p_new_status in ('heading_to_pickup','failed')) or
    (v_status='heading_to_pickup' and p_new_status in ('picked_up','failed')) or
    (v_status='picked_up' and p_new_status in ('heading_to_customer','failed')) or
    (v_status='heading_to_customer' and p_new_status in ('delivered','failed'))
  ) then raise exception 'Invalid delivery status transition'; end if;
  update public.delivery_courier_assignments set
    status=p_new_status,
    picked_up_at=case when p_new_status='picked_up' then now() else picked_up_at end,
    delivered_at=case when p_new_status='delivered' then now() else delivered_at end,
    updated_at=now()
  where id=p_assignment_id;
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type)
  values(p_assignment_id,(select auth.uid()),p_new_status);
end;
$$;

-- Exact customer data is released only after the assigned courier confirms pickup.
create or replace function public.get_delivery_handoff(p_delivery_request_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_request public.service_requests%rowtype;
  v_customer_org uuid;
  v_details public.delivery_handoff_details%rowtype;
  v_allowed boolean := false;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select * into v_request from public.service_requests r
  where r.id=p_delivery_request_id and r.request_type='delivery';
  if v_request.id is null then raise exception 'Delivery request not found'; end if;
  v_customer_org:=coalesce(v_request.parent_request_id,v_request.id);
  select d.* into v_details from public.delivery_handoff_details d where d.request_id=v_customer_org;
  if v_details.request_id is null then raise exception 'Customer delivery details are not available yet'; end if;
  select r.organization_id into v_customer_org from public.service_requests r where r.id=v_details.request_id;
  if private.is_org_member(v_customer_org) then
    v_allowed:=true;
  else
    select exists(
      select 1 from public.delivery_courier_assignments a
      where a.delivery_request_id=p_delivery_request_id
        and a.courier_user_id=(select auth.uid())
        and a.status in ('picked_up','heading_to_customer','delivered')
    ) into v_allowed;
  end if;
  if not v_allowed then
    raise exception 'Customer details are available to the customer or assigned courier after pickup only'
      using errcode='42501';
  end if;
  return jsonb_build_object(
    'contact_name',v_details.contact_name,'contact_phone',v_details.contact_phone,
    'dropoff_address',v_details.dropoff_address,
    'dropoff_latitude',v_details.dropoff_latitude,'dropoff_longitude',v_details.dropoff_longitude,
    'map_url','https://www.openstreetmap.org/?mlat='||v_details.dropoff_latitude::text||
      '&mlon='||v_details.dropoff_longitude::text||'#map=17/'||
      v_details.dropoff_latitude::text||'/'||v_details.dropoff_longitude::text
  );
end;
$$;

revoke all on function public.list_delivery_couriers(uuid) from public,anon;
revoke all on function public.get_delivery_assignment_status(uuid) from public,anon;
revoke all on function public.update_courier_presence(uuid,boolean,double precision,double precision,text) from public,anon;
revoke all on function public.assign_delivery_courier(uuid,uuid) from public,anon;
revoke all on function public.list_my_delivery_tasks() from public,anon;
revoke all on function public.respond_to_delivery_assignment(uuid,text) from public,anon;
revoke all on function public.update_delivery_assignment_status(uuid,text) from public,anon;
grant execute on function public.list_delivery_couriers(uuid) to authenticated;
grant execute on function public.get_delivery_assignment_status(uuid) to authenticated;
grant execute on function public.update_courier_presence(uuid,boolean,double precision,double precision,text) to authenticated;
grant execute on function public.assign_delivery_courier(uuid,uuid) to authenticated;
grant execute on function public.list_my_delivery_tasks() to authenticated;
grant execute on function public.respond_to_delivery_assignment(uuid,text) to authenticated;
grant execute on function public.update_delivery_assignment_status(uuid,text) to authenticated;
