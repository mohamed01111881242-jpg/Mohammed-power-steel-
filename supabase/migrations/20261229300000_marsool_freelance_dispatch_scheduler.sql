-- Trusted pg_cron worker for automatic nearest-first freelance Marsool rounds.
-- A request gets at most five expanding-radius rounds (5/10/20/40/80 km).
alter table public.marsool_delivery_requests
  add column if not exists dispatch_exhausted boolean not null default false;
-- The worker runs as PostgreSQL, while client-facing dispatch remains permission-gated.
create or replace function public.marsool_support_dispatch_freelance_round(
  p_request_id uuid,
  p_batch_size integer default 5,
  p_idempotency_key text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_request public.marsool_delivery_requests%rowtype;
  v_lat numeric;
  v_lon numeric;
  v_radius numeric;
  v_round integer;
  v_candidate record;
  v_assignment_id uuid;
  v_count integer := 0;
  v_key text;
begin
  if not (session_user = 'postgres' and v_actor is null)
     and (v_actor is null or not public.admin_check_platform_permission('support.manage')) then
    raise exception 'Marsool dispatch permission required' using errcode='42501';
  end if;
  if p_request_id is null or p_batch_size is null or p_batch_size not between 1 and 20
     or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 80 then
    raise exception 'Request, batch size and idempotency key are required' using errcode='22023';
  end if;

  select * into v_request from public.marsool_delivery_requests
  where id=p_request_id for update;
  if not found then raise exception 'Marsool request not found' using errcode='P0002'; end if;
  if v_request.request_status not in ('open','offered') or v_request.dispatch_exhausted then
    raise exception 'Request is not eligible for freelance dispatch';
  end if;
  if v_request.quoted_fare is null or v_request.quoted_fare < 0 then
    raise exception 'A confirmed non-null delivery fare is required before dispatch';
  end if;
  if v_request.next_dispatch_at is not null and v_request.next_dispatch_at > now() then
    raise exception 'Next dispatch round is not due yet';
  end if;

  v_lat := coalesce(
    nullif(v_request.origin_snapshot->>'latitude','')::numeric,
    nullif(v_request.origin_snapshot->>'lat','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'latitude','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'lat','')::numeric
  );
  v_lon := coalesce(
    nullif(v_request.origin_snapshot->>'longitude','')::numeric,
    nullif(v_request.origin_snapshot->>'lng','')::numeric,
    nullif(v_request.origin_snapshot->>'lon','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'longitude','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'lng','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'lon','')::numeric
  );
  if v_lat is null or v_lon is null or v_lat not between -90 and 90 or v_lon not between -180 and 180 then
    raise exception 'Request origin must include valid latitude and longitude';
  end if;

  v_round := v_request.dispatch_round;
  v_radius := case v_round when 0 then 5 when 1 then 10 when 2 then 20 when 3 then 40 else 80 end;

  for v_candidate in
    select p.user_id,
      (6371 * 2 * asin(sqrt(
        power(sin(radians((pr.last_latitude-v_lat)/2)),2) +
        cos(radians(v_lat))*cos(radians(pr.last_latitude))*
        power(sin(radians((pr.last_longitude-v_lon)/2)),2)
      )))::numeric(10,3) as distance_km
    from public.marsool_courier_profiles p
    join public.marsool_presence pr on pr.courier_user_id=p.user_id
    where p.courier_kind='freelance' and p.approval_status='approved'
      and p.account_status='active' and pr.is_available
      and pr.last_latitude is not null and pr.last_longitude is not null
      and pr.heartbeat_at >= now()-interval '2 minutes'
      and pr.last_location_at >= now()-interval '2 minutes'
      and not exists (
        select 1 from public.marsool_dispatch_assignments a
        where a.courier_user_id=p.user_id
          and (a.assignment_status='accepted'
            or (a.assignment_status='offered' and a.expires_at>now()))
      )
      and not exists (
        select 1 from public.marsool_dispatch_assignments prior
        where prior.request_id=p_request_id and prior.courier_user_id=p.user_id
      )
      and (6371 * 2 * asin(sqrt(
        power(sin(radians((pr.last_latitude-v_lat)/2)),2) +
        cos(radians(v_lat))*cos(radians(pr.last_latitude))*
        power(sin(radians((pr.last_longitude-v_lon)/2)),2)
      ))) <= v_radius
    order by distance_km,p.user_id
    limit p_batch_size
    for update of p skip locked
  loop
    v_key := trim(p_idempotency_key)||':'||v_round||':'||v_candidate.user_id::text;
    insert into public.marsool_dispatch_assignments(
      request_id,courier_user_id,courier_kind,company_contract_id,
      assignment_status,offered_at,expires_at,idempotency_key
    ) values (
      p_request_id,v_candidate.user_id,'freelance',null,'offered',
      now(),now()+interval '45 seconds',left(v_key,100)
    ) returning id into v_assignment_id;

    insert into public.marsool_dispatch_events(
      request_id,assignment_id,actor_user_id,event_type,
      previous_status,resulting_status,event_details,idempotency_key
    ) values (
      p_request_id,v_assignment_id,v_actor,'freelance_offer_sent',
      v_request.request_status,'offered',
      jsonb_build_object('courier_user_id',v_candidate.user_id,
        'distance_km',v_candidate.distance_km,'radius_km',v_radius,'round',v_round),
      left(v_key,100)||':event'
    );
    v_count := v_count+1;
  end loop;

  update public.marsool_delivery_requests
  set request_status=case when v_count>0 then 'offered' else request_status end,
      dispatch_round=dispatch_round+1,dispatch_radius_km=v_radius,
      dispatch_exhausted=(v_round >= 4),
      next_dispatch_at=case when v_round >= 4 then null else now()+interval '45 seconds' end,
      updated_at=now()
  where id=p_request_id;

  return jsonb_build_object('request_id',p_request_id,'round',v_round,
    'radius_km',v_radius,'offers_created',v_count,
    'next_round_at',case when v_round >= 4 then null else now()+interval '45 seconds' end,
    'next_radius_km',case when v_round >= 4 then null else case v_round when 0 then 10 when 1 then 20 when 2 then 40 else 80 end end,
    'dispatch_exhausted',v_round >= 4);
end;
$function$;


create or replace function public.marsool_get_my_freelance_presence()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $presence$
declare
  v_actor uuid := (select auth.uid());
  v_presence public.marsool_presence%rowtype;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if not exists (
    select 1 from public.marsool_courier_profiles p
    where p.user_id=v_actor and p.courier_kind='freelance'
      and p.approval_status='approved' and p.account_status='active'
  ) then
    raise exception 'Approved active freelance Marsool courier required' using errcode='42501';
  end if;
  select * into v_presence from public.marsool_presence
  where courier_user_id=v_actor;
  if not found then return jsonb_build_object('is_available',false); end if;
  return jsonb_build_object(
    'is_available',v_presence.is_available,
    'heartbeat_at',v_presence.heartbeat_at,
    'last_location_at',v_presence.last_location_at
  );
end;
$presence$;
revoke all on function public.marsool_get_my_freelance_presence() from public,anon;
grant execute on function public.marsool_get_my_freelance_presence() to authenticated;

create or replace function public.marsool_run_freelance_dispatch_scheduler()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request record;
  v_processed integer := 0;
  v_offers integer := 0;
  v_errors integer := 0;
  v_result jsonb;
begin
  if session_user <> 'postgres' then
    raise exception 'Scheduler may only run from the PostgreSQL cron role' using errcode='42501';
  end if;

  for v_request in
    select r.id
    from public.marsool_delivery_requests r
    where r.request_status in ('open','offered')
      and not r.dispatch_exhausted
      and (r.next_dispatch_at is null or r.next_dispatch_at <= now())
    order by coalesce(r.next_dispatch_at,r.created_at),r.created_at
    limit 25
  loop
    begin
      v_result := public.marsool_support_dispatch_freelance_round(
        v_request.id,5,
        left('auto:'||v_request.id::text||':'||
          (select r.dispatch_round from public.marsool_delivery_requests r where r.id=v_request.id),80)
      );
      v_processed := v_processed+1;
      v_offers := v_offers+coalesce((v_result->>'offers_created')::integer,0);
    exception when others then
      v_errors := v_errors+1;
      insert into public.marsool_dispatch_events(
        request_id,actor_user_id,event_type,resulting_status,event_details,idempotency_key
      ) values (
        v_request.id,null,'freelance_dispatch_scheduler_error',null,
        jsonb_build_object('sqlstate',sqlstate,'error',left(sqlerrm,300)),
        'scheduler-error:'||v_request.id::text||':'||
          floor(extract(epoch from now())/60)::bigint::text
      ) on conflict (idempotency_key) do nothing;
    end;
  end loop;

  return jsonb_build_object('processed',v_processed,'offers_created',v_offers,'errors',v_errors);
end;
$function$;

revoke all on function public.marsool_run_freelance_dispatch_scheduler() from public,anon,authenticated,service_role;
grant execute on function public.marsool_run_freelance_dispatch_scheduler() to postgres;
comment on function public.marsool_run_freelance_dispatch_scheduler() is
  'PostgreSQL-cron-only worker; launches due nearest-first Marsool freelance offer rounds and records isolated failures.';

do $schedule$
declare v_job_id bigint;
begin
  select jobid into v_job_id from cron.job
  where jobname='marsool-freelance-dispatch-every-minute'
  limit 1;
  if v_job_id is null then
    perform cron.schedule(
      'marsool-freelance-dispatch-every-minute',
      '* * * * *',
      'select public.marsool_run_freelance_dispatch_scheduler();'
    );
  end if;
end;
$schedule$;
