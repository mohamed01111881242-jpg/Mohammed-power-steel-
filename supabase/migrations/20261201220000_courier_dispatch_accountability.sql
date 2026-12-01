-- Unified courier dispatch attempts, company accountability, and external restaurant delivery.
-- This migration is additive; it preserves existing delivery assignments and handoff rules.

create table if not exists public.delivery_request_pickup_locations (
  delivery_request_id uuid primary key references public.service_requests(id) on delete cascade,
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  pickup_address text not null check (length(trim(pickup_address)) between 5 and 500),
  pickup_latitude double precision not null check (pickup_latitude between -90 and 90),
  pickup_longitude double precision not null check (pickup_longitude between -180 and 180),
  ready_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.delivery_request_pickup_locations enable row level security;
revoke all on public.delivery_request_pickup_locations from public,anon,authenticated;

create table if not exists public.delivery_dispatch_attempts (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
  assignment_id uuid not null references public.delivery_courier_assignments(id) on delete cascade,
  provider_organization_id uuid not null references public.organizations(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  attempt_number integer not null check (attempt_number > 0),
  offered_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '45 seconds'),
  responded_at timestamptz,
  outcome text not null default 'offered'
    check (outcome in ('offered','accepted','rejected','no_response','cancelled','excused','disputed')),
  reason text,
  created_at timestamptz not null default now(),
  unique(delivery_request_id,attempt_number),
  unique(delivery_request_id,courier_user_id,attempt_number)
);
create index if not exists delivery_dispatch_attempts_request_idx
  on public.delivery_dispatch_attempts(delivery_request_id,attempt_number desc);
create index if not exists delivery_dispatch_attempts_courier_idx
  on public.delivery_dispatch_attempts(courier_user_id,created_at desc);
alter table public.delivery_dispatch_attempts enable row level security;
revoke all on public.delivery_dispatch_attempts from public,anon,authenticated;

create table if not exists public.delivery_company_ledger (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  delivery_request_id uuid not null references public.service_requests(id) on delete restrict,
  attempt_id uuid not null references public.delivery_dispatch_attempts(id) on delete restrict,
  amount_egp numeric(12,2) not null check (amount_egp <> 0),
  entry_type text not null check (entry_type in ('non_response_fee','reversal')),
  status text not null default 'pending_review'
    check (status in ('pending_review','disputed','posted','reversed','waived')),
  dispute_note text,
  description text not null,
  created_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  reversal_of uuid references public.delivery_company_ledger(id),
  unique(attempt_id,entry_type)
);
create index if not exists delivery_company_ledger_org_idx
  on public.delivery_company_ledger(organization_id,created_at desc);
alter table public.delivery_company_ledger enable row level security;
revoke all on public.delivery_company_ledger from public,anon,authenticated;

create table if not exists public.courier_reliability_events (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete cascade,
  delivery_request_id uuid references public.service_requests(id) on delete set null,
  attempt_id uuid references public.delivery_dispatch_attempts(id) on delete set null,
  event_type text not null check (event_type in ('rejected','no_response','late_pickup','excused','corrected')),
  impact smallint not null default 0,
  reason text,
  status text not null default 'recorded' check (status in ('recorded','disputed','excused','reversed')),
  created_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz
);
create index if not exists courier_reliability_events_courier_idx
  on public.courier_reliability_events(organization_id,courier_user_id,created_at desc);
alter table public.courier_reliability_events enable row level security;
revoke all on public.courier_reliability_events from public,anon,authenticated;

-- A restaurant can create a delivery-only request for an order received outside Maaref.
create or replace function public.create_external_delivery_request(
  p_restaurant_organization_id uuid,
  p_title text,
  p_city text,
  p_pickup_address text,
  p_pickup_latitude double precision,
  p_pickup_longitude double precision,
  p_ready_at timestamptz,
  p_contact_name text,
  p_contact_phone text,
  p_dropoff_address text,
  p_dropoff_latitude double precision,
  p_dropoff_longitude double precision,
  p_notes text default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_request_id uuid;
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
     or not exists(select 1 from public.organizations o where o.id=p_restaurant_organization_id and o.account_type='restaurant') then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;
  if nullif(trim(p_title),'') is null or nullif(trim(p_city),'') is null
     or nullif(trim(p_pickup_address),'') is null or nullif(trim(p_contact_name),'') is null
     or nullif(trim(p_contact_phone),'') is null or nullif(trim(p_dropoff_address),'') is null
     or p_pickup_latitude not between -90 and 90 or p_pickup_longitude not between -180 and 180
     or p_dropoff_latitude not between -90 and 90 or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Complete and valid pickup and delivery details are required';
  end if;
  insert into public.service_requests(
    organization_id,created_by,request_type,title,details,city,status,is_public
  ) values(
    p_restaurant_organization_id,(select auth.uid()),'delivery',
    'طلب توصيل خارجي: '||left(trim(p_title),150),
    coalesce(nullif(trim(p_notes),''),'طلب توصيل خارجي أدخله المطعم.'),
    trim(p_city),'open',true
  ) returning id into v_request_id;

  insert into public.delivery_handoff_details(
    request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude
  ) values(
    v_request_id,trim(p_contact_name),trim(p_contact_phone),trim(p_dropoff_address),
    p_dropoff_latitude,p_dropoff_longitude
  );

  insert into public.delivery_request_pickup_locations(
    delivery_request_id,restaurant_organization_id,pickup_address,
    pickup_latitude,pickup_longitude,ready_at
  ) values(
    v_request_id,p_restaurant_organization_id,trim(p_pickup_address),
    p_pickup_latitude,p_pickup_longitude,p_ready_at
  );
  return v_request_id;
end;
$$;

-- Create/update a courier offer and keep a distinct, auditable 45-second attempt.
create or replace function public.assign_delivery_courier(
  p_delivery_request_id uuid, p_courier_user_id uuid
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_org uuid; v_assignment uuid; v_active integer; v_attempt integer;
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
  perform 1 from public.memberships m
    where m.organization_id=v_org and m.user_id=p_courier_user_id for update;
  if not found then raise exception 'Courier must be a member of this delivery company'; end if;
  select count(*)::integer into v_active
  from public.delivery_courier_assignments a
  where a.courier_user_id=p_courier_user_id
    and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
    and a.delivery_request_id<>p_delivery_request_id;
  if v_active>=2 then raise exception 'Courier already has the maximum of two active tasks'; end if;
  if exists(select 1 from public.delivery_courier_assignments a
    where a.delivery_request_id=p_delivery_request_id
      and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
    raise exception 'This delivery already has an active or completed courier assignment';
  end if;

  insert into public.delivery_courier_assignments(
    delivery_request_id,provider_organization_id,courier_user_id,assigned_by,status,
    offered_at,responded_at,picked_up_at,delivered_at,updated_at
  ) values(
    p_delivery_request_id,v_org,p_courier_user_id,(select auth.uid()),'offered',now(),null,null,null,now()
  )
  on conflict(delivery_request_id) do update set
    provider_organization_id=excluded.provider_organization_id,
    courier_user_id=excluded.courier_user_id,assigned_by=excluded.assigned_by,
    status='offered',offered_at=now(),responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now()
  returning id into v_assignment;

  select coalesce(max(a.attempt_number),0)+1 into v_attempt
  from public.delivery_dispatch_attempts a where a.delivery_request_id=p_delivery_request_id;
  insert into public.delivery_dispatch_attempts(
    delivery_request_id,assignment_id,provider_organization_id,courier_user_id,attempt_number
  ) values(p_delivery_request_id,v_assignment,v_org,p_courier_user_id,v_attempt);
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type,event_details)
  values(v_assignment,(select auth.uid()),'assigned',jsonb_build_object('courier_user_id',p_courier_user_id,'attempt_number',v_attempt,'response_seconds',45));
  return v_assignment;
end;
$$;

-- Record reject/no-response, reliability impact, and the company's 5 EGP fee exactly once.
create or replace function public.respond_to_delivery_assignment(
  p_assignment_id uuid, p_decision text
)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_org uuid; v_status text; v_courier uuid; v_active integer;
  v_request uuid; v_attempt public.delivery_dispatch_attempts%rowtype; v_outcome text;
begin
  if p_decision not in ('accepted','declined') then raise exception 'Invalid courier decision'; end if;
  select provider_organization_id,status,courier_user_id,delivery_request_id
    into v_org,v_status,v_courier,v_request
  from public.delivery_courier_assignments where id=p_assignment_id for update;
  if v_courier is distinct from (select auth.uid()) then
    raise exception 'Only the assigned courier can respond' using errcode='42501';
  end if;
  perform 1 from public.memberships where organization_id=v_org and user_id=(select auth.uid()) for update;
  if v_status<>'offered' then raise exception 'This assignment is no longer awaiting a response'; end if;
  select * into v_attempt from public.delivery_dispatch_attempts
    where delivery_request_id=v_request and courier_user_id=v_courier and outcome='offered'
    order by attempt_number desc limit 1 for update;
  if v_attempt.id is null then raise exception 'Dispatch attempt was not found'; end if;

  if now()>v_attempt.expires_at then
    v_outcome:='no_response';
    update public.delivery_courier_assignments set status='declined',responded_at=now(),updated_at=now()
      where id=p_assignment_id;
  elsif p_decision='declined' then
    v_outcome:='rejected';
    update public.delivery_courier_assignments set status='declined',responded_at=now(),updated_at=now()
      where id=p_assignment_id;
  else
    select count(*)::integer into v_active from public.delivery_courier_assignments
      where courier_user_id=(select auth.uid())
        and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
        and id<>p_assignment_id;
    if v_active>=2 then raise exception 'You already have two active delivery tasks'; end if;
    v_outcome:='accepted';
    update public.delivery_courier_assignments set status='accepted',responded_at=now(),updated_at=now()
      where id=p_assignment_id;
    update public.delivery_courier_presence set is_available=(v_active+1<2),updated_at=now()
      where organization_id=v_org and user_id=(select auth.uid());
  end if;

  update public.delivery_dispatch_attempts set outcome=v_outcome,responded_at=now()
    where id=v_attempt.id;
  if v_outcome in ('rejected','no_response') then
    insert into public.courier_reliability_events(
      organization_id,courier_user_id,delivery_request_id,attempt_id,event_type,impact,reason
    ) values(
      v_org,v_courier,v_request,v_attempt.id,
      case when v_outcome='rejected' then 'rejected' else 'no_response' end,-1,
      case when v_outcome='rejected' then 'رفض العرض' else 'انتهت مهلة 45 ثانية دون رد' end
    );
    insert into public.delivery_company_ledger(
      organization_id,delivery_request_id,attempt_id,amount_egp,entry_type,status,description
    ) values(
      v_org,v_request,v_attempt.id,5,'non_response_fee','pending_review',
      case when v_outcome='rejected' then 'رسم رفض مندوب للطلب' else 'رسم عدم استجابة مندوب خلال 45 ثانية' end
    ) on conflict(attempt_id,entry_type) do nothing;
  end if;
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type,event_details)
  values(p_assignment_id,(select auth.uid()),v_outcome,jsonb_build_object('attempt_id',v_attempt.id,'attempt_number',v_attempt.attempt_number));
end;
$$;

-- Server-side expiry and next-courier selection. Nearest pickup wins when coordinates exist;
-- otherwise workload and latest heartbeat provide the deterministic fallback.
create or replace function public.advance_delivery_courier(p_delivery_request_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_assignment public.delivery_courier_assignments%rowtype;
  v_attempt public.delivery_dispatch_attempts%rowtype; v_next uuid; v_active integer;
  v_org uuid; v_attempt_no integer; v_pickup_lat double precision; v_pickup_lng double precision;
begin
  select * into v_assignment from public.delivery_courier_assignments
    where delivery_request_id=p_delivery_request_id for update;
  if v_assignment.id is null then raise exception 'Delivery assignment not found'; end if;
  v_org:=v_assignment.provider_organization_id;
  if not private.has_org_role(v_org,array['owner','admin','manager']) then
    raise exception 'Delivery company manager access required' using errcode='42501';
  end if;
  if v_assignment.status='offered' then
    select * into v_attempt from public.delivery_dispatch_attempts
      where delivery_request_id=p_delivery_request_id and outcome='offered'
      order by attempt_number desc limit 1 for update;
    if v_attempt.id is not null and now()<v_attempt.expires_at then
      return jsonb_build_object('state','waiting','seconds_left',greatest(0,ceil(extract(epoch from(v_attempt.expires_at-now())))::integer));
    end if;
    if v_attempt.id is not null then
      update public.delivery_dispatch_attempts set outcome='no_response'
        where id=v_attempt.id and outcome='offered';
      insert into public.courier_reliability_events(
        organization_id,courier_user_id,delivery_request_id,attempt_id,event_type,impact,reason
      ) values(v_org,v_attempt.courier_user_id,p_delivery_request_id,v_attempt.id,'no_response',-1,'انتهت مهلة 45 ثانية دون رد');
      insert into public.delivery_company_ledger(
        organization_id,delivery_request_id,attempt_id,amount_egp,entry_type,status,description
      ) values(v_org,p_delivery_request_id,v_attempt.id,5,'non_response_fee','pending_review','رسم عدم استجابة خلال 45 ثانية')
      on conflict(attempt_id,entry_type) do nothing;
      update public.delivery_courier_assignments set status='declined',responded_at=now(),updated_at=now()
        where id=v_assignment.id;
      insert into public.delivery_assignment_events(assignment_id,event_type,event_details)
      values(v_assignment.id,'expired',jsonb_build_object('attempt_id',v_attempt.id));
    end if;
  elsif v_assignment.status not in ('declined','failed') then
    return jsonb_build_object('state',v_assignment.status);
  end if;

  select pickup_latitude,pickup_longitude into v_pickup_lat,v_pickup_lng
    from public.delivery_request_pickup_locations where delivery_request_id=p_delivery_request_id;
  select m.user_id into v_next
  from public.memberships m
  join public.delivery_courier_presence p on p.organization_id=m.organization_id and p.user_id=m.user_id
  where m.organization_id=v_org and m.user_id<>v_assignment.courier_user_id
    and p.is_available and p.last_seen_at>now()-interval '3 minutes'
    and (select count(*) from public.delivery_courier_assignments a
      where a.courier_user_id=m.user_id
      and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer'))<2
    and not exists(select 1 from public.delivery_dispatch_attempts x
      where x.delivery_request_id=p_delivery_request_id and x.courier_user_id=m.user_id)
  order by
    case when v_pickup_lat is not null and p.current_latitude is not null
      then (p.current_latitude-v_pickup_lat)^2+(p.current_longitude-v_pickup_lng)^2
      else 999999 end,
    (select count(*) from public.delivery_courier_assignments a
      where a.courier_user_id=m.user_id
      and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
    p.last_seen_at desc
  limit 1;

  if v_next is null then return jsonb_build_object('state','no_available_courier'); end if;
  perform 1 from public.memberships where organization_id=v_org and user_id=v_next for update;
  select count(*)::integer into v_active from public.delivery_courier_assignments a
    where a.courier_user_id=v_next
      and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');
  if v_active>=2 then return jsonb_build_object('state','no_available_courier'); end if;
  update public.delivery_courier_assignments set courier_user_id=v_next,status='offered',
    assigned_by=(select auth.uid()),offered_at=now(),responded_at=null,updated_at=now()
    where id=v_assignment.id;
  select coalesce(max(attempt_number),0)+1 into v_attempt_no
    from public.delivery_dispatch_attempts where delivery_request_id=p_delivery_request_id;
  insert into public.delivery_dispatch_attempts(
    delivery_request_id,assignment_id,provider_organization_id,courier_user_id,attempt_number
  ) values(p_delivery_request_id,v_assignment.id,v_org,v_next,v_attempt_no);
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type,event_details)
  values(v_assignment.id,(select auth.uid()),'reassigned',jsonb_build_object('courier_user_id',v_next,'attempt_number',v_attempt_no,'response_seconds',45));
  return jsonb_build_object('state','offered','courier_user_id',v_next,'attempt_number',v_attempt_no,'response_seconds',45);
end;
$$;

create or replace function public.get_my_courier_reliability(p_organization_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_user uuid:=(select auth.uid()); v_result jsonb;
begin
  if v_user is null or not private.is_org_member(p_organization_id) then
    raise exception 'Courier membership required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'rejected',count(*) filter(where event_type='rejected' and status='recorded'),
    'no_response',count(*) filter(where event_type='no_response' and status='recorded'),
    'late_pickup',count(*) filter(where event_type='late_pickup' and status='recorded'),
    'score_impact',coalesce(sum(impact) filter(where status='recorded'),0),
    'events',coalesce(jsonb_agg(jsonb_build_object('id',id,'event_type',event_type,'reason',reason,'status',status,'created_at',created_at) order by created_at desc),'[]'::jsonb)
  ) into v_result
  from public.courier_reliability_events
  where organization_id=p_organization_id and courier_user_id=v_user;
  return coalesce(v_result,'{}'::jsonb);
end;
$$;

create or replace function public.get_delivery_company_accountability(p_organization_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_result jsonb;
begin
  if not private.has_org_role(p_organization_id,array['owner','admin','manager','finance']) then
    raise exception 'Delivery company manager access required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'pending_fees',coalesce(sum(amount_egp) filter(where status in ('pending_review','disputed')),0),
    'posted_fees',coalesce(sum(amount_egp) filter(where status='posted'),0),
    'reversed_fees',coalesce(sum(amount_egp) filter(where status='reversed'),0),
    'entries',coalesce(jsonb_agg(jsonb_build_object('id',id,'request_id',delivery_request_id,'attempt_id',attempt_id,'amount_egp',amount_egp,'status',status,'description',description,'created_at',created_at) order by created_at desc),'[]'::jsonb)
  ) into v_result
  from public.delivery_company_ledger where organization_id=p_organization_id;
  return coalesce(v_result,'{}'::jsonb);
end;
$$;

create unique index if not exists courier_late_pickup_once_idx
 on public.courier_reliability_events(delivery_request_id,event_type)
 where event_type='late_pickup';

create or replace function public.report_courier_late_pickup(
  p_assignment_id uuid, p_reason text default null
)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_assignment public.delivery_courier_assignments%rowtype;
  v_pickup public.delivery_request_pickup_locations%rowtype;
begin
  select * into v_assignment from public.delivery_courier_assignments
    where id=p_assignment_id for update;
  if v_assignment.id is null or not private.has_org_role(v_assignment.provider_organization_id,array['owner','admin','manager']) then
    raise exception 'Company manager access required' using errcode='42501';
  end if;
  if v_assignment.status<>'heading_to_pickup' then
    raise exception 'Courier must be heading to pickup';
  end if;
  select * into v_pickup from public.delivery_request_pickup_locations
    where delivery_request_id=v_assignment.delivery_request_id;
  if v_pickup.ready_at is null or now()<v_pickup.ready_at+interval '15 minutes' then
    raise exception 'The pickup grace period has not elapsed';
  end if;
  insert into public.courier_reliability_events(
    organization_id,courier_user_id,delivery_request_id,event_type,impact,reason
  ) values(
    v_assignment.provider_organization_id,v_assignment.courier_user_id,
    v_assignment.delivery_request_id,'late_pickup',-1,
    coalesce(nullif(trim(p_reason),''),'تجاوز مهلة الاستلام بعد جاهزية المطعم وفترة السماح')
  ) on conflict do nothing;
end;
$$;

revoke all on function public.create_external_delivery_request(uuid,text,text,text,double precision,double precision,timestamptz,text,text,text,double precision,double precision,text) from public,anon;
revoke all on function public.assign_delivery_courier(uuid,uuid) from public,anon;
revoke all on function public.respond_to_delivery_assignment(uuid,text) from public,anon;
revoke all on function public.advance_delivery_courier(uuid) from public,anon;
revoke all on function public.get_my_courier_reliability(uuid) from public,anon;
revoke all on function public.get_delivery_company_accountability(uuid) from public,anon;
revoke all on function public.report_courier_late_pickup(uuid,text) from public,anon;
grant execute on function public.create_external_delivery_request(uuid,text,text,text,double precision,double precision,timestamptz,text,text,text,double precision,double precision,text) to authenticated;
grant execute on function public.assign_delivery_courier(uuid,uuid) to authenticated;
grant execute on function public.respond_to_delivery_assignment(uuid,text) to authenticated;
grant execute on function public.advance_delivery_courier(uuid) to authenticated;
grant execute on function public.get_my_courier_reliability(uuid) to authenticated;
grant execute on function public.get_delivery_company_accountability(uuid) to authenticated;
grant execute on function public.report_courier_late_pickup(uuid,text) to authenticated;

create or replace function public.review_delivery_company_fee(p_ledger_id uuid,p_decision text)
returns void language plpgsql security definer set search_path=''
as $$
declare v_entry public.delivery_company_ledger%rowtype;
begin
 select * into v_entry from public.delivery_company_ledger where id=p_ledger_id for update;
 if v_entry.id is null or not private.is_platform_admin() then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if v_entry.status not in ('pending_review','disputed') or p_decision not in ('posted','reversed','waived') then
  raise exception 'Fee cannot be reviewed in its current state';
 end if;
 update public.delivery_company_ledger set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now()
 where id=p_ledger_id;
 if p_decision='reversed' then
  insert into public.delivery_company_ledger(
   organization_id,delivery_request_id,attempt_id,amount_egp,entry_type,status,
   description,reviewed_by,reviewed_at,reversal_of
  ) values(
   v_entry.organization_id,v_entry.delivery_request_id,v_entry.attempt_id,
   -v_entry.amount_egp,'reversal','posted','عكس رسم رفض/عدم استجابة بعد المراجعة',
   (select auth.uid()),now(),v_entry.id
  ) on conflict(attempt_id,entry_type) do nothing;
 end if;
end;
$$;

create or replace function public.dispute_courier_reliability_event(p_event_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
begin
 update public.courier_reliability_events set status='disputed',reason=coalesce(nullif(trim(p_reason),''),reason)
 where id=p_event_id and courier_user_id=(select auth.uid()) and status='recorded';
 if not found then raise exception 'Event not found or cannot be disputed'; end if;
end;
$$;

create or replace function public.list_company_courier_reliability_events(p_organization_id uuid)
returns setof public.courier_reliability_events
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 return query select * from public.courier_reliability_events
 where organization_id=p_organization_id order by created_at desc limit 200;
end;
$$;

create or replace function public.review_courier_reliability_event(p_event_id uuid,p_decision text,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
declare v_event public.courier_reliability_events%rowtype;
begin
 select * into v_event from public.courier_reliability_events where id=p_event_id for update;
 if v_event.id is null or not private.has_org_role(v_event.organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if v_event.status not in ('recorded','disputed') or p_decision not in ('recorded','excused') then
  raise exception 'Event cannot be reviewed in its current state';
 end if;
 update public.courier_reliability_events set status=p_decision,
  impact=case when p_decision='excused' then 0 else impact end,
  reason=coalesce(nullif(trim(p_reason),''),reason),
  reviewed_by=(select auth.uid()),reviewed_at=now()
 where id=p_event_id;
end;
$$;

revoke all on function public.review_delivery_company_fee(uuid,text) from public,anon;
revoke all on function public.dispute_courier_reliability_event(uuid,text) from public,anon;
revoke all on function public.list_company_courier_reliability_events(uuid) from public,anon;
revoke all on function public.review_courier_reliability_event(uuid,text,text) from public,anon;
grant execute on function public.review_delivery_company_fee(uuid,text) to authenticated;
grant execute on function public.dispute_courier_reliability_event(uuid,text) to authenticated;
grant execute on function public.list_company_courier_reliability_events(uuid) to authenticated;
grant execute on function public.review_courier_reliability_event(uuid,text,text) to authenticated;

create or replace function public.list_company_courier_team(p_organization_id uuid)
returns table(
 user_id uuid,email text,member_role text,is_available boolean,
 active_task_count integer,last_seen_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,m.member_role,coalesce(p.is_available,false),
  (select count(*)::integer from public.delivery_courier_assignments a
   where a.courier_user_id=m.user_id
    and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.last_seen_at
 from public.memberships m join auth.users u on u.id=m.user_id
 left join public.delivery_courier_presence p
  on p.organization_id=m.organization_id and p.user_id=m.user_id
 where m.organization_id=p_organization_id
 order by coalesce(p.is_available,false) desc,p.last_seen_at desc nulls last;
end;
$$;
revoke all on function public.list_company_courier_team(uuid) from public,anon;
grant execute on function public.list_company_courier_team(uuid) to authenticated;

create or replace function public.dispute_delivery_company_fee(p_ledger_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v_entry public.delivery_company_ledger%rowtype;
begin
 select * into v_entry from public.delivery_company_ledger where id=p_ledger_id for update;
 if v_entry.id is null or not private.has_org_role(v_entry.organization_id,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 if v_entry.status<>'pending_review' or nullif(trim(p_reason),'') is null then
  raise exception 'A pending fee and a clear dispute reason are required';
 end if;
 update public.delivery_company_ledger set status='disputed',dispute_note=trim(p_reason)
 where id=p_ledger_id;
end;
$$;

create or replace function public.list_platform_delivery_fees()
returns setof public.delivery_company_ledger
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.is_platform_admin() then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query select * from public.delivery_company_ledger
 where status in ('pending_review','disputed') order by created_at asc limit 500;
end;
$$;
revoke all on function public.dispute_delivery_company_fee(uuid,text) from public,anon;
revoke all on function public.list_platform_delivery_fees() from public,anon;
grant execute on function public.dispute_delivery_company_fee(uuid,text) to authenticated;
grant execute on function public.list_platform_delivery_fees() to authenticated;
