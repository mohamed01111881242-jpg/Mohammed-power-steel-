-- Replace the temporary-courier hard-coded owner-email gate with delegated
-- platform permissions. Financial settlement writes require a separate grant.
-- This migration is additive to the existing platform staff permission model.

create or replace function public.admin_list_temp_courier_bookings()
returns table(
  booking_id uuid,
  title text,
  city text,
  area text,
  status text,
  starts_at timestamptz,
  ends_at timestamptz,
  requester_kind text,
  requester_user_id uuid,
  selected_courier_user_id uuid,
  accepted_amount_egp numeric,
  applications_count bigint,
  open_incidents bigint
)
language plpgsql
stable
security definer
set search_path to ''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_platform_permission('couriers.read') then
    raise exception 'غير مصرح: صلاحية قراءة حجوزات المندوب المؤقت مطلوبة';
  end if;

  return query
  select b.id,b.title,b.city,b.area,b.status,b.starts_at,b.ends_at,
         b.requester_kind,b.requester_user_id,b.selected_courier_user_id,
         b.accepted_amount_egp,
         (select count(*) from public.maaref_temp_courier_applications a
          where a.booking_id=b.id),
         (select count(*) from public.maaref_temp_courier_incidents i
          where i.booking_id=b.id and i.status in ('open','under_review'))
  from public.maaref_temp_courier_bookings b
  order by b.created_at desc
  limit 500;
end
$function$;

create or replace function public.admin_list_temp_courier_incidents()
returns table(
  incident_id uuid,
  booking_id uuid,
  title text,
  city text,
  area text,
  reported_by uuid,
  incident_type text,
  description text,
  incident_status text,
  booking_status text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path to ''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_platform_permission('safety.read') then
    raise exception 'غير مصرح: صلاحية قراءة اعتراضات المندوب مطلوبة';
  end if;

  return query
  select i.id,i.booking_id,b.title,b.city,b.area,i.reported_by,
         i.incident_type,i.description,i.status,b.status,i.created_at
  from public.maaref_temp_courier_incidents i
  join public.maaref_temp_courier_bookings b on b.id=i.booking_id
  where i.status in ('open','under_review')
  order by i.created_at asc
  limit 300;
end
$function$;

create or replace function public.admin_resolve_temp_courier_incident(
  p_incident_id uuid,
  p_decision text,
  p_resolution_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  i public.maaref_temp_courier_incidents%rowtype;
  b public.maaref_temp_courier_bookings%rowtype;
  v_next text;
  v_has_financial_rows boolean := false;
begin
  if (select auth.uid()) is null
     or not private.has_platform_permission('safety.manage') then
    raise exception 'غير مصرح: صلاحية حل اعتراضات السلامة مطلوبة';
  end if;

  if p_decision is null or p_decision not in ('resume','complete','cancel','reject') then
    raise exception 'قرار المراجعة غير صالح';
  end if;

  -- Lock in a fixed order: incident, booking, then affected settlements by id.
  select * into i
  from public.maaref_temp_courier_incidents
  where id=p_incident_id
  for update;

  if not found or i.status not in ('open','under_review') then
    raise exception 'الاعتراض غير موجود أو تمت مراجعته';
  end if;

  select * into b
  from public.maaref_temp_courier_bookings
  where id=i.booking_id
  for update;

  if not found then
    raise exception 'الحجز المرتبط بالاعتراض غير موجود';
  end if;

  if p_decision='cancel' then
    perform 1
    from public.maaref_temp_courier_settlements s
    where s.booking_id=i.booking_id and s.status in ('pending','disputed')
    order by s.id
    for update;
    select exists(
      select 1 from public.maaref_temp_courier_settlements s
      where s.booking_id=i.booking_id and s.status in ('pending','disputed')
    ) into v_has_financial_rows;
  else
    perform 1
    from public.maaref_temp_courier_settlements s
    where s.booking_id=i.booking_id and s.status='disputed'
    order by s.id
    for update;
    select exists(
      select 1 from public.maaref_temp_courier_settlements s
      where s.booking_id=i.booking_id and s.status='disputed'
    ) into v_has_financial_rows;
  end if;

  -- Check finance authorization only after locking every row this decision
  -- could mutate, preventing a concurrent status change from bypassing it.
  if v_has_financial_rows
     and not private.has_platform_permission('finance.manage') then
    raise exception 'غير مصرح: يتطلب هذا القرار صلاحية إدارة التسويات المالية';
  end if;

  if p_decision in ('resume','reject') then
    v_next=coalesce(nullif(i.status_before_dispute,'disputed'),b.status);
  elsif p_decision='complete' then
    if b.checked_out_at is null then
      raise exception 'لا يمكن إغلاق العمل كمكتمل قبل تسجيل الانصراف النهائي';
    end if;
    v_next='completed';
  else
    v_next='cancelled';
  end if;

  update public.maaref_temp_courier_incidents
  set status=case when p_decision='reject' then 'rejected' else 'resolved' end,
      resolution_note=left(coalesce(p_resolution_note,''),1500),
      resolved_by=auth.uid(),
      resolved_at=now()
  where id=p_incident_id;

  update public.maaref_temp_courier_bookings
  set status=v_next,updated_at=now()
  where id=i.booking_id and status in ('disputed','active','booked','completed');

  if p_decision='cancel' then
    update public.maaref_temp_courier_settlements
    set status='cancelled',updated_at=now()
    where booking_id=i.booking_id and status in ('pending','disputed');
  elsif p_decision in ('resume','reject','complete') then
    update public.maaref_temp_courier_settlements
    set status='pending',updated_at=now()
    where booking_id=i.booking_id and status='disputed';
  end if;

  insert into public.maaref_temp_courier_events(
    booking_id,actor_user_id,event_type,details
  ) values(
    i.booking_id,auth.uid(),'admin_dispute_resolved',
    jsonb_build_object(
      'incident_id',i.id,
      'decision',p_decision,
      'new_booking_status',v_next
    )
  );

  perform private.queue_maaref_notification(
    b.requester_user_id,
    'temp_dispute_resolved:'||i.id::text,
    'courier_booking',
    'تمت مراجعة اعتراض الحجز',
    'قرار الإدارة: '||p_decision||'. '||left(coalesce(p_resolution_note,''),300),
    '/customer.html#temp-bookings',
    jsonb_build_object('booking_id',b.id,'incident_id',i.id,'decision',p_decision)
  );

  if b.selected_courier_user_id is not null then
    perform private.queue_maaref_notification(
      b.selected_courier_user_id,
      'temp_dispute_resolved:'||i.id::text,
      'courier_booking',
      'تمت مراجعة اعتراض الحجز',
      'قرار الإدارة: '||p_decision||'. '||left(coalesce(p_resolution_note,''),300),
      '/courier.html#temp-bookings',
      jsonb_build_object('booking_id',b.id,'incident_id',i.id,'decision',p_decision)
    );
  end if;

  return jsonb_build_object('status','resolved','booking_status',v_next);
end
$function$;

revoke all on function public.admin_list_temp_courier_bookings() from public, anon;
revoke all on function public.admin_list_temp_courier_incidents() from public, anon;
revoke all on function public.admin_resolve_temp_courier_incident(uuid,text,text) from public, anon;
grant execute on function public.admin_list_temp_courier_bookings() to authenticated, service_role;
grant execute on function public.admin_list_temp_courier_incidents() to authenticated, service_role;
grant execute on function public.admin_resolve_temp_courier_incident(uuid,text,text) to authenticated, service_role;
