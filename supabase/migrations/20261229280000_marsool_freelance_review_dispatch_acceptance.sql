-- Marsool freelance review, dispatch offer and atomic single-winner acceptance.
-- This lane uses only Marsool-owned tables and keeps company/direct-restaurant couriers isolated.

create table public.marsool_courier_review_events (
  id uuid primary key default gen_random_uuid(),
  courier_user_id uuid not null references public.marsool_courier_profiles(user_id) on delete restrict,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  previous_approval_status text not null,
  resulting_approval_status text not null,
  reason text,
  idempotency_key text not null unique,
  created_at timestamptz not null default now()
);
create index marsool_courier_review_events_courier_time_idx
  on public.marsool_courier_review_events(courier_user_id, created_at desc);
alter table public.marsool_courier_review_events enable row level security;
revoke all on public.marsool_courier_review_events from anon, authenticated;

create or replace function public.marsool_admin_review_freelance_courier(
  p_courier_user_id uuid,
  p_decision text,
  p_reason text,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_profile public.marsool_courier_profiles%rowtype;
  v_existing public.marsool_courier_review_events%rowtype;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator permission required' using errcode = '42501';
  end if;
  if p_courier_user_id is null
     or p_decision is null
     or p_decision not in ('approved','rejected','suspended','revoked')
     or char_length(trim(coalesce(p_reason,''))) not between 3 and 1000
     or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
    raise exception 'Courier, valid decision, reason and idempotency key are required' using errcode = '22023';
  end if;

  select * into v_profile
  from public.marsool_courier_profiles
  where user_id = p_courier_user_id
  for update;
  if not found or v_profile.courier_kind <> 'freelance' then
    raise exception 'Freelance Marsool courier profile not found' using errcode = 'P0002';
  end if;

  select * into v_existing
  from public.marsool_courier_review_events
  where idempotency_key = trim(p_idempotency_key);
  if found then
    if v_existing.courier_user_id is distinct from p_courier_user_id
       or v_existing.actor_user_id is distinct from v_actor
       or v_existing.resulting_approval_status is distinct from p_decision then
      raise exception 'Review idempotency key conflicts with another decision';
    end if;
    return jsonb_build_object('courier_user_id',p_courier_user_id,
      'approval_status',v_existing.resulting_approval_status,'replayed',true);
  end if;

  if v_profile.approval_status not in ('pending','approved','rejected','suspended') then
    raise exception 'This courier profile is not eligible for review';
  end if;
  if v_profile.approval_status = p_decision then
    raise exception 'Courier already has this approval status';
  end if;

  update public.marsool_courier_profiles
  set approval_status = p_decision,
      updated_at = now()
  where user_id = p_courier_user_id;

  if p_decision <> 'approved' then
    update public.marsool_presence
    set is_available = false, updated_at = now()
    where courier_user_id = p_courier_user_id;
  end if;

  insert into public.marsool_courier_review_events(
    courier_user_id,actor_user_id,previous_approval_status,
    resulting_approval_status,reason,idempotency_key
  ) values (
    p_courier_user_id,v_actor,v_profile.approval_status,
    p_decision,trim(p_reason),trim(p_idempotency_key)
  );

  return jsonb_build_object('courier_user_id',p_courier_user_id,
    'approval_status',p_decision,'replayed',false);
end;
$function$;

create or replace function public.marsool_support_offer_freelance_delivery(
  p_request_id uuid,
  p_courier_user_id uuid,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_request public.marsool_delivery_requests%rowtype;
  v_profile public.marsool_courier_profiles%rowtype;
  v_presence public.marsool_presence%rowtype;
  v_existing public.marsool_dispatch_assignments%rowtype;
  v_assignment public.marsool_dispatch_assignments%rowtype;
  v_expires timestamptz := now() + interval '45 seconds';
begin
  if v_actor is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Marsool dispatch permission required' using errcode = '42501';
  end if;
  if p_request_id is null or p_courier_user_id is null
     or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 100 then
    raise exception 'Request, courier and valid idempotency key are required' using errcode = '22023';
  end if;

  select * into v_request from public.marsool_delivery_requests
  where id=p_request_id for update;
  if not found then raise exception 'Marsool request not found' using errcode = 'P0002'; end if;

  select * into v_existing from public.marsool_dispatch_assignments
  where courier_user_id=p_courier_user_id
    and idempotency_key=trim(p_idempotency_key);
  if found then
    if v_existing.request_id is distinct from p_request_id
       or v_existing.courier_kind <> 'freelance' then
      raise exception 'Dispatch idempotency key conflicts with another assignment';
    end if;
    return jsonb_build_object('assignment_id',v_existing.id,
      'request_id',p_request_id,'status',v_existing.assignment_status,
      'expires_at',v_existing.expires_at,'replayed',true);
  end if;

  if v_request.request_status not in ('open','offered') then
    raise exception 'Request is not open for freelance dispatch';
  end if;

  select * into v_profile from public.marsool_courier_profiles
  where user_id=p_courier_user_id for share;
  if not found or v_profile.courier_kind <> 'freelance'
     or v_profile.approval_status <> 'approved'
     or v_profile.account_status <> 'active' then
    raise exception 'Courier is not an approved active freelance Marsool courier';
  end if;

  select * into v_presence from public.marsool_presence
  where courier_user_id=p_courier_user_id for share;
  if not found or not v_presence.is_available
     or v_presence.heartbeat_at is null
     or v_presence.heartbeat_at < now()-interval '2 minutes'
     or v_presence.last_location_at is null
     or v_presence.last_location_at < now()-interval '2 minutes' then
    raise exception 'Courier is not currently online with a fresh location';
  end if;

  if exists (
    select 1 from public.marsool_dispatch_assignments a
    where a.courier_user_id=p_courier_user_id
      and (a.assignment_status='accepted'
        or (a.assignment_status='offered' and a.expires_at > now()))
  ) then
    raise exception 'Courier already has an active offer or assignment';
  end if;

  insert into public.marsool_dispatch_assignments(
    request_id,courier_user_id,courier_kind,company_contract_id,
    assignment_status,offered_at,expires_at,idempotency_key
  ) values (
    p_request_id,p_courier_user_id,'freelance',null,
    'offered',now(),v_expires,trim(p_idempotency_key)
  ) returning * into v_assignment;

  update public.marsool_delivery_requests
  set request_status='offered',updated_at=now()
  where id=p_request_id and request_status in ('open','offered');

  insert into public.marsool_dispatch_events(
    request_id,assignment_id,actor_user_id,event_type,
    previous_status,resulting_status,event_details,idempotency_key
  ) values (
    p_request_id,v_assignment.id,v_actor,'freelance_offer_sent',
    v_request.request_status,'offered',
    jsonb_build_object('courier_user_id',p_courier_user_id,'expires_at',v_expires),
    trim(p_idempotency_key)||':offered'
  );

  return jsonb_build_object('assignment_id',v_assignment.id,
    'request_id',p_request_id,'status','offered',
    'expires_at',v_expires,'accept_window_seconds',45,'replayed',false);
end;
$function$;

create or replace function public.marsool_freelance_accept_offer(
  p_assignment_id uuid,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_assignment public.marsool_dispatch_assignments%rowtype;
  v_request public.marsool_delivery_requests%rowtype;
  v_profile public.marsool_courier_profiles%rowtype;
  v_existing public.marsool_dispatch_events%rowtype;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_assignment_id is null
     or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
    raise exception 'Assignment and valid idempotency key are required' using errcode = '22023';
  end if;

  -- Read request id first, then always lock request before assignment.
  select * into v_assignment from public.marsool_dispatch_assignments
  where id=p_assignment_id;
  if not found then raise exception 'Dispatch offer not found' using errcode = 'P0002'; end if;
  if v_assignment.courier_user_id is distinct from v_actor
     or v_assignment.courier_kind <> 'freelance' then
    raise exception 'Only the invited freelance courier may accept this offer'
      using errcode = '42501';
  end if;

  select * into v_request from public.marsool_delivery_requests
  where id=v_assignment.request_id for update;
  if not found then raise exception 'Original Marsool request not found'; end if;

  select * into v_assignment from public.marsool_dispatch_assignments
  where id=p_assignment_id for update;

  select * into v_existing from public.marsool_dispatch_events
  where idempotency_key=trim(p_idempotency_key);
  if found then
    if v_existing.assignment_id is distinct from p_assignment_id
       or v_existing.actor_user_id is distinct from v_actor
       or v_existing.event_type <> 'freelance_offer_accepted' then
      raise exception 'Acceptance idempotency key conflicts with another event';
    end if;
    return jsonb_build_object('assignment_id',p_assignment_id,
      'request_id',v_assignment.request_id,'status',v_assignment.assignment_status,
      'replayed',true);
  end if;

  if v_assignment.assignment_status='accepted'
     and v_request.request_status='accepted' then
    return jsonb_build_object('assignment_id',p_assignment_id,
      'request_id',v_assignment.request_id,'status','accepted','replayed',true);
  end if;
  if v_assignment.assignment_status <> 'offered' then
    raise exception 'This offer is no longer available';
  end if;
  if v_assignment.expires_at <= now() then
    update public.marsool_dispatch_assignments
    set assignment_status='expired',responded_at=now()
    where id=p_assignment_id;
    update public.marsool_delivery_requests
    set request_status=case when exists (
      select 1 from public.marsool_dispatch_assignments a
      where a.request_id=v_assignment.request_id
        and a.id<>p_assignment_id and a.assignment_status='offered'
        and a.expires_at>now()
    ) then 'offered' else 'open' end,updated_at=now()
    where id=v_assignment.request_id and request_status='offered';
    return jsonb_build_object('assignment_id',p_assignment_id,
      'request_id',v_assignment.request_id,'status','expired',
      'replayed',false,'message','Offer expired; request can be dispatched again');
  end if;
  if v_request.request_status not in ('open','offered') then
    raise exception 'Another courier has already accepted or the request is closed';
  end if;

  select * into v_profile from public.marsool_courier_profiles
  where user_id=v_actor for share;
  if not found or v_profile.courier_kind<>'freelance'
     or v_profile.approval_status<>'approved'
     or v_profile.account_status<>'active' then
    raise exception 'Courier is no longer eligible to accept offers' using errcode='42501';
  end if;

  -- A dispatch on another request may have claimed this courier immediately
  -- before this acceptance obtained the profile lock. Recheck after the lock.
  if exists (
    select 1 from public.marsool_dispatch_assignments a
    where a.courier_user_id=v_actor
      and a.id<>p_assignment_id
      and (a.assignment_status='accepted'
        or (a.assignment_status='offered' and a.expires_at>now()))
  ) then
    raise exception 'Courier already has another active offer or assignment';
  end if;

  update public.marsool_dispatch_assignments
  set assignment_status='accepted',responded_at=now()
  where id=p_assignment_id and assignment_status='offered';

  if not found then raise exception 'Offer was claimed by another operation'; end if;

  update public.marsool_delivery_requests
  set request_status='accepted',updated_at=now()
  where id=v_request.id and request_status in ('open','offered');
  if not found then raise exception 'Request was already accepted or closed'; end if;

  update public.marsool_dispatch_assignments
  set assignment_status='cancelled',responded_at=now()
  where request_id=v_request.id and id<>p_assignment_id
    and assignment_status='offered';

  insert into public.marsool_dispatch_events(
    request_id,assignment_id,actor_user_id,event_type,
    previous_status,resulting_status,event_details,idempotency_key
  ) values (
    v_request.id,p_assignment_id,v_actor,'freelance_offer_accepted',
    'offered','accepted',jsonb_build_object('accepted_at',now()),
    trim(p_idempotency_key)
  ), (
    v_request.id,p_assignment_id,v_actor,'request_assigned',
    v_request.request_status,'accepted',
    jsonb_build_object('courier_user_id',v_actor),
    'marsool-request-assigned:'||v_request.id::text
  );

  return jsonb_build_object('assignment_id',p_assignment_id,
    'request_id',v_request.id,'status','accepted','replayed',false);
end;
$function$;

revoke all on function public.marsool_admin_review_freelance_courier(uuid,text,text,text) from public,anon;
revoke all on function public.marsool_support_offer_freelance_delivery(uuid,uuid,text) from public,anon;
revoke all on function public.marsool_freelance_accept_offer(uuid,text) from public,anon;
grant execute on function public.marsool_admin_review_freelance_courier(uuid,text,text,text) to authenticated;
grant execute on function public.marsool_support_offer_freelance_delivery(uuid,uuid,text) to authenticated;
grant execute on function public.marsool_freelance_accept_offer(uuid,text) to authenticated;

comment on function public.marsool_admin_review_freelance_courier(uuid,text,text,text) is
  'Platform-admin-only approval/rejection/suspension for independent freelance Marsool profiles, with immutable review events.';
comment on function public.marsool_support_offer_freelance_delivery(uuid,uuid,text) is
  'Support-managed 45-second offer to one approved, online freelance Marsool courier; company and restaurant courier lanes are excluded.';
comment on function public.marsool_freelance_accept_offer(uuid,text) is
  'Atomic single-winner acceptance: locks the Marsool request, accepts one freelance courier and cancels competing offers.';
