-- Restored hosted migration 20261204003405.
-- Temporary-courier safety incidents, courier SOS, and owner-only resolution.
create table if not exists public.maaref_temp_courier_incidents (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.maaref_temp_courier_bookings(id) on delete cascade,
  reported_by uuid not null references auth.users(id) on delete restrict,
  incident_type text not null check (incident_type in ('late','no_show','payment','safety','work_scope','damage','other')),
  description text not null check (length(trim(description)) between 5 and 2000),
  evidence jsonb not null default '[]'::jsonb,
  status text not null default 'open' check (status in ('open','under_review','resolved','rejected')),
  resolution_note text not null default '',
  resolved_by uuid references auth.users(id) on delete set null,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  status_before_dispute text
);

create index if not exists maaref_temp_courier_incidents_booking_idx
  on public.maaref_temp_courier_incidents(booking_id,created_at desc);

alter table public.maaref_temp_courier_incidents enable row level security;
revoke all on public.maaref_temp_courier_incidents from public,anon,authenticated;
grant select on public.maaref_temp_courier_incidents to authenticated;
grant all on public.maaref_temp_courier_incidents to service_role;

drop policy if exists maaref_temp_incident_participant_read on public.maaref_temp_courier_incidents;
create policy maaref_temp_incident_participant_read
on public.maaref_temp_courier_incidents for select to authenticated
using (
  reported_by = (select auth.uid())
  or exists (
    select 1 from public.maaref_temp_courier_bookings b
    where b.id = maaref_temp_courier_incidents.booking_id
      and (
        b.requester_user_id = (select auth.uid())
        or b.selected_courier_user_id = (select auth.uid())
        or exists (
          select 1 from public.memberships m
          where m.organization_id = b.requester_organization_id
            and m.user_id = (select auth.uid())
            and m.member_role = any(array['owner','admin','manager'])
        )
      )
  )
);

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
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or lower(coalesce(auth.jwt()->>'email','')) <> 'mohamed01111881242@gmail.com' then
    raise exception 'غير مصرح: إدارة المنصة فقط';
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
set search_path = ''
as $function$
declare
  i public.maaref_temp_courier_incidents%rowtype;
  b public.maaref_temp_courier_bookings%rowtype;
  v_next text;
begin
  if auth.uid() is null
     or lower(coalesce(auth.jwt()->>'email','')) <> 'mohamed01111881242@gmail.com' then
    raise exception 'غير مصرح: إدارة المنصة فقط';
  end if;
  if p_decision not in ('resume','complete','cancel','reject') then
    raise exception 'قرار المراجعة غير صالح';
  end if;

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

  if p_decision in ('resume','reject') then
    v_next := coalesce(nullif(i.status_before_dispute,'disputed'),b.status);
  elsif p_decision='complete' then
    if b.checked_out_at is null then
      raise exception 'لا يمكن إغلاق العمل كمكتمل قبل تسجيل الانصراف النهائي';
    end if;
    v_next := 'completed';
  else
    v_next := 'cancelled';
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

  insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
  values(
    i.booking_id,auth.uid(),'admin_dispute_resolved',
    jsonb_build_object('incident_id',i.id,'decision',p_decision,'new_booking_status',v_next)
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

create or replace function public.trigger_temp_courier_sos(
  p_booking_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_details text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  b public.maaref_temp_courier_bookings%rowtype;
  v_incident uuid;
  v_admin uuid;
  v_map text;
begin
  if auth.uid() is null then
    raise exception 'يجب تسجيل الدخول';
  end if;
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90
     or p_longitude not between -180 and 180 then
    raise exception 'يجب إرسال موقع صحيح لتفعيل الاستغاثة';
  end if;

  select * into b
  from public.maaref_temp_courier_bookings
  where id=p_booking_id and selected_courier_user_id=auth.uid()
  for update;

  if not found or b.status not in ('booked','active') then
    raise exception 'الاستغاثة متاحة للمندوب المسند إليه حجز نشط أو مؤكد فقط';
  end if;

  v_map := 'https://www.google.com/maps?q='||p_latitude::text||','||p_longitude::text;

  insert into public.maaref_temp_courier_incidents(
    booking_id,reported_by,incident_type,description,evidence,status_before_dispute
  )
  values(
    p_booking_id,auth.uid(),'safety',
    left('نداء استغاثة SOS من المندوب. الموقع: '||v_map||'. التفاصيل: '||
      coalesce(trim(p_details),'لم يضف المندوب تفاصيل.'),2000),
    jsonb_build_array(jsonb_build_object(
      'latitude',p_latitude,'longitude',p_longitude,'maps_url',v_map,'captured_at',now()
    )),
    b.status
  )
  returning id into v_incident;

  update public.maaref_temp_courier_bookings
  set status='disputed',updated_at=now()
  where id=p_booking_id;

  update public.maaref_temp_courier_settlements
  set status='disputed',updated_at=now()
  where booking_id=p_booking_id and status='pending';

  insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
  values(
    p_booking_id,auth.uid(),'courier_sos_triggered',
    jsonb_build_object('incident_id',v_incident,'maps_url',v_map)
  );

  perform private.queue_maaref_notification(
    b.requester_user_id,
    'temp_sos:'||v_incident::text||':requester',
    'courier_safety',
    'استغاثة عاجلة من المندوب',
    'أرسل المندوب نداء استغاثة أثناء حجز العمل المؤقت. افتح الخريطة واتصل به فورًا: '||v_map,
    case when b.requester_kind='organization'
      then '/provider.html#temp-bookings'
      else '/customer.html#temp-bookings'
    end,
    jsonb_build_object('booking_id',p_booking_id,'incident_id',v_incident,'maps_url',v_map)
  );

  select u.id into v_admin
  from auth.users u
  where lower(u.email)='mohamed01111881242@gmail.com'
  limit 1;

  if v_admin is not null and v_admin<>b.requester_user_id then
    perform private.queue_maaref_notification(
      v_admin,
      'temp_sos:'||v_incident::text||':admin',
      'courier_safety',
      'SOS مندوب — يلزم تدخل الإدارة',
      'تم استلام نداء استغاثة في حجز مندوب مؤقت. الموقع: '||v_map,
      '/admin.html#temp-courier-incidents',
      jsonb_build_object(
        'booking_id',p_booking_id,'incident_id',v_incident,
        'courier_user_id',auth.uid(),'maps_url',v_map
      )
    );
  end if;

  return jsonb_build_object('status','sos_sent','incident_id',v_incident,'maps_url',v_map);
end
$function$;

revoke all on function public.admin_list_temp_courier_incidents() from public,anon;
revoke all on function public.admin_resolve_temp_courier_incident(uuid,text,text) from public,anon;
revoke all on function public.trigger_temp_courier_sos(uuid,double precision,double precision,text) from public,anon;
grant execute on function public.admin_list_temp_courier_incidents() to authenticated;
grant execute on function public.admin_resolve_temp_courier_incident(uuid,text,text) to authenticated;
grant execute on function public.trigger_temp_courier_sos(uuid,double precision,double precision,text) to authenticated;
