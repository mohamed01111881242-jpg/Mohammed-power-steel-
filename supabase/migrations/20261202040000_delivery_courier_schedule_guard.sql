-- Enforce courier availability, fresh location, working hours and approved leave at assignment time.
CREATE OR REPLACE FUNCTION public.assign_delivery_courier(p_delivery_request_id uuid, p_courier_user_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if not exists(select 1 from public.delivery_courier_presence p
    where p.organization_id=v_org and p.user_id=p_courier_user_id
      and p.is_available and p.last_seen_at>now()-interval '3 minutes') then
    raise exception 'Courier is not currently available or location is stale';
  end if;
  if not public.is_courier_scheduled_now(v_org,p_courier_user_id) then
    raise exception 'Courier is outside scheduled working hours';
  end if;
  if exists(select 1 from public.courier_leave_requests l
    where l.organization_id=v_org and l.courier_user_id=p_courier_user_id
      and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then
    raise exception 'Courier is on approved leave or temporary pause';
  end if;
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
$function$;

CREATE OR REPLACE FUNCTION public.advance_delivery_courier(p_delivery_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    and public.is_courier_scheduled_now(m.organization_id,m.user_id)
    and not exists(select 1 from public.courier_leave_requests l
      where l.organization_id=m.organization_id and l.courier_user_id=m.user_id
        and l.status='approved' and l.starts_at<=now() and l.ends_at>now())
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
$function$;
