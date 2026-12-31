-- Safe retry for restaurant-initiated Marsoul dispatch.
-- Runs from pg_cron as postgres; never changes hosted production by itself until this migration is deployed.
create or replace function public.marsoul_restaurant_dispatch_job(p_job_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_job public.marsoul_jobs%rowtype;
  v_courier record;
  v_assignment uuid;
  v_live integer:=0;
  v_created integer:=0;
begin
  select * into v_job from public.marsoul_jobs where id=p_job_id for update;
  if v_job.id is null or v_job.restaurant_organization_id is null
     or not (private.has_org_role(v_job.restaurant_organization_id,array['owner','admin','manager'])
       or (v_job.customer_user_id=(select auth.uid())
         and v_job.customer_approved_fee_egp is not null
         and v_job.customer_approved_fee_egp=v_job.delivery_fee_egp)) then
    raise exception 'Restaurant manager or approved delivery customer access required' using errcode='42501';
  end if;
  if v_job.status not in ('ready','dispatching') or v_job.restaurant_approved_fee_egp is null
     or v_job.customer_approved_fee_egp is distinct from v_job.delivery_fee_egp then
    raise exception 'يجب اعتماد المطعم والعميل لسعر التوصيل قبل الإرسال للمندوبين';
  end if;

  update public.marsoul_delivery_assignments
    set status='expired',responded_at=coalesce(responded_at,now()),updated_at=now()
  where job_id=p_job_id and status in ('offered','price_change_requested') and expires_at<=now();

  if exists(select 1 from public.marsoul_delivery_assignments where job_id=p_job_id
    and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')) then
    return jsonb_build_object('status','already_assigned','job_id',p_job_id,'offers_sent',0);
  end if;

  select count(*) into v_live
  from public.marsoul_delivery_assignments
  where job_id=p_job_id and status in ('offered','price_change_requested') and expires_at>now();

  if v_live>=3 then
    return jsonb_build_object('status','dispatching','job_id',p_job_id,'offers_sent',0,'live_offers',v_live);
  end if;

  for v_courier in
    select * from public.marsoul_restaurant_nearby_couriers(p_job_id)
    order by distance_km asc nulls last
  loop
    exit when v_live+v_created>=3;
    -- Never recycle a courier who has already declined or timed out for this job.
    if exists(select 1 from public.marsoul_delivery_assignments a
      where a.job_id=p_job_id and a.courier_user_id=v_courier.courier_user_id) then
      continue;
    end if;
    perform 1 from public.marsoul_courier_profiles
      where user_id=v_courier.courier_user_id for update;
    if (select count(*) from public.marsoul_delivery_assignments a
        where a.courier_user_id=v_courier.courier_user_id
          and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer'))>=2 then
      continue;
    end if;
    insert into public.marsoul_delivery_assignments(
      job_id,courier_user_id,pickup_distance_km,pickup_eta_minutes
    ) values(p_job_id,v_courier.courier_user_id,v_courier.distance_km,v_courier.eta_minutes)
    returning id into v_assignment;
    insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
    values(p_job_id,v_assignment,(select auth.uid()),'restaurant_offer_created',
      jsonb_build_object('distance_km',v_courier.distance_km,'eta_minutes',v_courier.eta_minutes,
        'offer_window_seconds',45,'retry',exists(select 1 from public.marsoul_delivery_assignments
          where job_id=p_job_id and id<>v_assignment)));
    v_created:=v_created+1;
  end loop;

  update public.marsoul_jobs set
    status=case when v_live+v_created>0 then 'dispatching' else 'ready' end,
    dispatch_requested_at=coalesce(dispatch_requested_at,now()),updated_at=now()
  where id=p_job_id;
  return jsonb_build_object('status',case when v_live+v_created>0 then 'offers_sent' else 'no_couriers_available' end,
    'offers_sent',v_created,'live_offers',v_live+v_created,'job_id',p_job_id);
end;
$$;

create or replace function private.marsoul_restaurant_dispatch_retry_tick()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_job record;
  v_previous_sub text:=current_setting('request.jwt.claim.sub',true);
  v_previous_claims text:=current_setting('request.jwt.claims',true);
  v_result jsonb;
  v_processed integer:=0;
  v_offers integer:=0;
begin
  if session_user<>'postgres' then
    raise exception 'Scheduler-only function' using errcode='42501';
  end if;

  for v_job in
    select j.id,j.restaurant_requested_by
    from public.marsoul_jobs j
    where j.restaurant_organization_id is not null
      and j.restaurant_requested_by is not null
      and j.dispatch_requested_at is not null
      and j.status in ('ready','dispatching')
      and j.restaurant_approved_fee_egp is not null
      and j.customer_approved_fee_egp=j.delivery_fee_egp
      and j.quote_valid
      and not exists(select 1 from public.marsoul_delivery_assignments a
        where a.job_id=j.id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer'))
    order by j.dispatch_requested_at,j.created_at
    for update of j skip locked
    limit 50
  loop
    perform set_config('request.jwt.claim.sub',v_job.restaurant_requested_by::text,true);
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub',v_job.restaurant_requested_by,'role','authenticated')::text,true);
    v_result:=public.marsoul_restaurant_dispatch_job(v_job.id);
    v_processed:=v_processed+1;
    v_offers:=v_offers+coalesce((v_result->>'offers_sent')::integer,0);
  end loop;

  perform set_config('request.jwt.claim.sub',coalesce(v_previous_sub,''),true);
  perform set_config('request.jwt.claims',coalesce(v_previous_claims,''),true);
  return jsonb_build_object('processed_jobs',v_processed,'offers_created',v_offers);
exception when others then
  perform set_config('request.jwt.claim.sub',coalesce(v_previous_sub,''),true);
  perform set_config('request.jwt.claims',coalesce(v_previous_claims,''),true);
  raise;
end;
$$;

revoke all on function private.marsoul_restaurant_dispatch_retry_tick() from public,anon,authenticated,service_role;
grant execute on function private.marsoul_restaurant_dispatch_retry_tick() to postgres;

do $schedule$
begin
  if not exists(select 1 from cron.job where jobname='marsoul-restaurant-dispatch-retry-every-minute') then
    perform cron.schedule(
      'marsoul-restaurant-dispatch-retry-every-minute',
      '* * * * *',
      'select private.marsoul_restaurant_dispatch_retry_tick();'
    );
  end if;
end
$schedule$;
