
create table if not exists public.maaref_temp_courier_bookings (
  id uuid primary key default gen_random_uuid(),
  requester_user_id uuid not null references auth.users(id) on delete restrict,
  requester_organization_id uuid references public.organizations(id) on delete restrict,
  requester_kind text not null check (requester_kind in ('individual','organization')),
  status text not null default 'open' check (status in ('open','booked','active','completed','cancelled','disputed','expired')),
  title text not null,
  work_description text not null,
  city text not null,
  area text not null,
  work_address text,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  work_days integer not null check (work_days between 1 and 30),
  hours_per_day numeric(4,1) not null check (hours_per_day between 1 and 16),
  pay_model text not null check (pay_model in ('fixed_day','fixed_total','negotiable')),
  offered_amount_egp numeric(12,2) not null default 0 check (offered_amount_egp >= 0),
  expected_tasks text,
  equipment_notes text,
  requester_contact_name text not null,
  requester_contact_phone text not null,
  selected_courier_user_id uuid references auth.users(id) on delete restrict,
  selected_courier_source text check (selected_courier_source in ('platform','company')),
  selected_courier_organization_id uuid references public.organizations(id) on delete restrict,
  accepted_amount_egp numeric(12,2),
  agreed_terms jsonb not null default '{}'::jsonb,
  checked_in_at timestamptz,
  checked_out_at timestamptz,
  actual_start_latitude double precision,
  actual_start_longitude double precision,
  actual_end_latitude double precision,
  actual_end_longitude double precision,
  requester_confirmed_at timestamptz,
  courier_confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint maaref_temp_courier_dates_valid check (ends_at > starts_at),
  constraint maaref_temp_courier_selected_consistent check (
    (selected_courier_user_id is null and selected_courier_source is null)
    or (selected_courier_user_id is not null and selected_courier_source is not null)
  )
);

create table if not exists public.maaref_temp_courier_applications (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.maaref_temp_courier_bookings(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  courier_source text not null check (courier_source in ('platform','company')),
  courier_organization_id uuid references public.organizations(id) on delete restrict,
  proposed_amount_egp numeric(12,2) not null default 0 check (proposed_amount_egp >= 0),
  message text not null default '',
  status text not null default 'submitted' check (status in ('submitted','accepted','declined','withdrawn')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (booking_id,courier_user_id),
  constraint maaref_temp_courier_application_source check (
    (courier_source='platform' and courier_organization_id is null)
    or (courier_source='company' and courier_organization_id is not null)
  )
);

create table if not exists public.maaref_temp_courier_events (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.maaref_temp_courier_bookings(id) on delete cascade,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  event_type text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists maaref_temp_courier_bookings_open_idx
  on public.maaref_temp_courier_bookings(status, starts_at, city, area);
create index if not exists maaref_temp_courier_bookings_requester_idx
  on public.maaref_temp_courier_bookings(requester_user_id, created_at desc);
create index if not exists maaref_temp_courier_bookings_courier_idx
  on public.maaref_temp_courier_bookings(selected_courier_user_id, starts_at, ends_at);
create index if not exists maaref_temp_courier_apps_courier_idx
  on public.maaref_temp_courier_applications(courier_user_id, status, created_at desc);
create index if not exists maaref_temp_courier_apps_booking_idx
  on public.maaref_temp_courier_applications(booking_id, status);

alter table public.maaref_temp_courier_bookings enable row level security;
alter table public.maaref_temp_courier_applications enable row level security;
alter table public.maaref_temp_courier_events enable row level security;

drop policy if exists maaref_temp_booking_participant_read on public.maaref_temp_courier_bookings;
create policy maaref_temp_booking_participant_read on public.maaref_temp_courier_bookings
for select to authenticated using (
  requester_user_id = auth.uid()
  or selected_courier_user_id = auth.uid()
  or exists (
    select 1 from public.memberships m
    where m.organization_id = requester_organization_id
      and m.user_id = auth.uid()
      and m.member_role in ('owner','admin','manager')
  )
);

drop policy if exists maaref_temp_application_participant_read on public.maaref_temp_courier_applications;
create policy maaref_temp_application_participant_read on public.maaref_temp_courier_applications
for select to authenticated using (
  courier_user_id = auth.uid()
  or exists (
    select 1 from public.maaref_temp_courier_bookings b
    where b.id = booking_id
      and (
        b.requester_user_id = auth.uid()
        or exists (select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))
      )
  )
);

drop policy if exists maaref_temp_event_participant_read on public.maaref_temp_courier_events;
create policy maaref_temp_event_participant_read on public.maaref_temp_courier_events
for select to authenticated using (
  actor_user_id = auth.uid()
  or exists (
    select 1 from public.maaref_temp_courier_bookings b
    where b.id=booking_id and (
      b.requester_user_id=auth.uid()
      or b.selected_courier_user_id=auth.uid()
      or exists (select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))
    )
  )
);

revoke all on public.maaref_temp_courier_bookings from anon, authenticated;
revoke all on public.maaref_temp_courier_applications from anon, authenticated;
revoke all on public.maaref_temp_courier_events from anon, authenticated;
grant select on public.maaref_temp_courier_bookings to authenticated;
grant select on public.maaref_temp_courier_applications to authenticated;
grant select on public.maaref_temp_courier_events to authenticated;

create or replace function public.maaref_temp_courier_is_requester(p_user_id uuid, p_org_id uuid)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
  select case when p_org_id is null then p_user_id=auth.uid()
  else exists(select 1 from public.memberships m where m.organization_id=p_org_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')) end
$$;

create or replace function public.create_temp_courier_booking(
  p_organization_id uuid,
  p_title text,
  p_work_description text,
  p_city text,
  p_area text,
  p_work_address text,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_work_days integer,
  p_hours_per_day numeric,
  p_pay_model text,
  p_offered_amount_egp numeric,
  p_expected_tasks text,
  p_equipment_notes text,
  p_contact_name text,
  p_contact_phone text
) returns uuid
language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_id uuid; v_kind text;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if coalesce(trim(p_title),'')='' or coalesce(trim(p_work_description),'')='' or coalesce(trim(p_city),'')='' or coalesce(trim(p_area),'')='' then
    raise exception 'أكمل عنوان العمل والوصف والمنطقة';
  end if;
  if p_starts_at < now() or p_starts_at > now()+interval '90 days' or p_ends_at <= p_starts_at then raise exception 'موعد العمل غير صالح'; end if;
  if p_work_days not between 1 and 30 or p_hours_per_day not between 1 and 16 then raise exception 'مدة العمل أو عدد الساعات غير صالح'; end if;
  if p_pay_model not in ('fixed_day','fixed_total','negotiable') or coalesce(p_offered_amount_egp,0)<0 then raise exception 'طريقة الأجر غير صالحة'; end if;
  if p_organization_id is null then v_kind:='individual';
  else
    if not exists(select 1 from public.memberships m where m.organization_id=p_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')) then
      raise exception 'لا تملك صلاحية الحجز لهذا النشاط';
    end if;
    v_kind:='organization';
  end if;
  insert into public.maaref_temp_courier_bookings(
    requester_user_id,requester_organization_id,requester_kind,title,work_description,city,area,work_address,
    starts_at,ends_at,work_days,hours_per_day,pay_model,offered_amount_egp,expected_tasks,equipment_notes,requester_contact_name,requester_contact_phone
  ) values (
    auth.uid(),p_organization_id,v_kind,trim(p_title),trim(p_work_description),trim(p_city),trim(p_area),nullif(trim(p_work_address),''),
    p_starts_at,p_ends_at,p_work_days,p_hours_per_day,p_pay_model,p_offered_amount_egp,nullif(trim(p_expected_tasks),''),nullif(trim(p_equipment_notes),''),trim(p_contact_name),trim(p_contact_phone)
  ) returning id into v_id;
  insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
  values(v_id,auth.uid(),'booking_created',jsonb_build_object('requester_kind',v_kind,'days',p_work_days,'hours_per_day',p_hours_per_day));
  return v_id;
end $$;

create or replace function public.list_available_temp_courier_bookings()
returns table(
  booking_id uuid, title text, work_description text, city text, area text,
  starts_at timestamptz, ends_at timestamptz, work_days integer, hours_per_day numeric,
  pay_model text, offered_amount_egp numeric, expected_tasks text, equipment_notes text,
  requester_label text, applications_count bigint
)
language plpgsql stable security definer set search_path=public,auth,pg_temp as $$
declare v_platform boolean; v_company_org uuid;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  select exists(select 1 from public.platform_courier_profiles p where p.user_id=auth.uid() and p.approval_status='approved') into v_platform;
  select m.organization_id into v_company_org
  from public.memberships m
  join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
  where m.user_id=auth.uid() and m.member_role='staff' and cp.company_status='active'
  order by cp.updated_at desc limit 1;
  if not v_platform and v_company_org is null then raise exception 'هذه الخدمة متاحة للمندوبين المعتمدين فقط'; end if;
  return query
  select b.id,b.title,b.work_description,b.city,b.area,b.starts_at,b.ends_at,b.work_days,b.hours_per_day,b.pay_model,b.offered_amount_egp,b.expected_tasks,b.equipment_notes,
    case when b.requester_kind='individual' then 'عميل من معارف' else coalesce(o.name,'جهة عمل على معارف') end,
    (select count(*) from public.maaref_temp_courier_applications a where a.booking_id=b.id and a.status='submitted')
  from public.maaref_temp_courier_bookings b
  left join public.organizations o on o.id=b.requester_organization_id
  where b.status='open' and b.starts_at>now() and b.requester_user_id<>auth.uid()
    and not exists(select 1 from public.maaref_temp_courier_applications a where a.booking_id=b.id and a.courier_user_id=auth.uid() and a.status in ('submitted','accepted'))
    and not exists(select 1 from public.maaref_temp_courier_bookings x where x.selected_courier_user_id=auth.uid() and x.status in ('booked','active') and tstzrange(x.starts_at,x.ends_at,'[)') && tstzrange(b.starts_at,b.ends_at,'[)'))
  order by b.starts_at asc;
end $$;

create or replace function public.apply_for_temp_courier_booking(
  p_booking_id uuid,p_proposed_amount_egp numeric,p_message text
) returns uuid
language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_booking public.maaref_temp_courier_bookings%rowtype; v_app uuid; v_source text; v_org uuid;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  select * into v_booking from public.maaref_temp_courier_bookings where id=p_booking_id for update;
  if not found or v_booking.status<>'open' or v_booking.starts_at<=now() then raise exception 'الحجز لم يعد متاحًا'; end if;
  if v_booking.requester_user_id=auth.uid() then raise exception 'لا يمكنك التقديم على حجزك'; end if;
  if exists(select 1 from public.platform_courier_profiles p where p.user_id=auth.uid() and p.approval_status='approved') then
    v_source:='platform'; v_org:=null;
  else
    select m.organization_id into v_org from public.memberships m join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
    where m.user_id=auth.uid() and m.member_role='staff' and cp.company_status='active' order by cp.updated_at desc limit 1;
    if v_org is null then raise exception 'يجب أن يكون حسابك مندوبًا معتمدًا أو عضوًا نشطًا بشركة توصيل'; end if;
    v_source:='company';
  end if;
  if exists(select 1 from public.maaref_temp_courier_bookings x where x.selected_courier_user_id=auth.uid() and x.status in ('booked','active') and tstzrange(x.starts_at,x.ends_at,'[)') && tstzrange(v_booking.starts_at,v_booking.ends_at,'[)')) then
    raise exception 'لديك حجز عمل آخر يتعارض مع هذه المدة';
  end if;
  insert into public.maaref_temp_courier_applications(booking_id,courier_user_id,courier_source,courier_organization_id,proposed_amount_egp,message)
  values(p_booking_id,auth.uid(),v_source,v_org,greatest(coalesce(p_proposed_amount_egp,0),0),left(coalesce(p_message,''),1200))
  on conflict(booking_id,courier_user_id) do update set proposed_amount_egp=excluded.proposed_amount_egp,message=excluded.message,status='submitted',updated_at=now()
  returning id into v_app;
  insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
  values(p_booking_id,auth.uid(),'courier_applied',jsonb_build_object('application_id',v_app,'courier_source',v_source));
  return v_app;
end $$;

create or replace function public.respond_temp_courier_application(p_application_id uuid,p_decision text,p_agreed_amount_egp numeric default null,p_terms jsonb default '{}'::jsonb)
returns jsonb
language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_app public.maaref_temp_courier_applications%rowtype; v_booking public.maaref_temp_courier_bookings%rowtype;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  if p_decision not in ('accept','decline') then raise exception 'قرار غير صالح'; end if;
  select a.* into v_app from public.maaref_temp_courier_applications a where a.id=p_application_id for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  select b.* into v_booking from public.maaref_temp_courier_bookings b where b.id=v_app.booking_id for update;
  if not public.maaref_temp_courier_is_requester(auth.uid(),v_booking.requester_organization_id) or (v_booking.requester_organization_id is null and v_booking.requester_user_id<>auth.uid()) then
    raise exception 'غير مصرح لك باتخاذ القرار';
  end if;
  if v_booking.status<>'open' or v_app.status<>'submitted' then raise exception 'الحجز أو طلب المندوب لم يعد مفتوحًا'; end if;
  if p_decision='decline' then
    update public.maaref_temp_courier_applications set status='declined',updated_at=now() where id=p_application_id;
    insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(v_booking.id,auth.uid(),'application_declined',jsonb_build_object('application_id',p_application_id));
    return jsonb_build_object('status','declined');
  end if;
  if exists(select 1 from public.maaref_temp_courier_bookings x where x.selected_courier_user_id=v_app.courier_user_id and x.status in ('booked','active') and tstzrange(x.starts_at,x.ends_at,'[)') && tstzrange(v_booking.starts_at,v_booking.ends_at,'[)')) then
    raise exception 'المندوب أصبح لديه حجز آخر متعارض';
  end if;
  update public.maaref_temp_courier_bookings set status='booked',selected_courier_user_id=v_app.courier_user_id,selected_courier_source=v_app.courier_source,selected_courier_organization_id=v_app.courier_organization_id,accepted_amount_egp=coalesce(p_agreed_amount_egp,nullif(v_app.proposed_amount_egp,0),offered_amount_egp),agreed_terms=coalesce(p_terms,'{}'::jsonb),updated_at=now() where id=v_booking.id;
  update public.maaref_temp_courier_applications set status=case when id=p_application_id then 'accepted' else 'declined' end,updated_at=now() where booking_id=v_booking.id and status='submitted';
  insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(v_booking.id,auth.uid(),'courier_selected',jsonb_build_object('courier_user_id',v_app.courier_user_id,'agreed_amount_egp',coalesce(p_agreed_amount_egp,nullif(v_app.proposed_amount_egp,0),v_booking.offered_amount_egp)));
  return jsonb_build_object('status','booked','courier_user_id',v_app.courier_user_id);
end $$;

create or replace function public.record_temp_courier_attendance(
  p_booking_id uuid,p_action text,p_latitude double precision default null,p_longitude double precision default null,p_note text default null
) returns jsonb
language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_booking public.maaref_temp_courier_bookings%rowtype;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  if p_action not in ('check_in','check_out') then raise exception 'حركة حضور غير صالحة'; end if;
  select * into v_booking from public.maaref_temp_courier_bookings where id=p_booking_id and selected_courier_user_id=auth.uid() for update;
  if not found then raise exception 'هذا الحجز ليس مسندًا إليك'; end if;
  if p_latitude is not null and (p_latitude not between -90 and 90 or p_longitude not between -180 and 180) then raise exception 'إحداثيات غير صالحة'; end if;
  if p_action='check_in' then
    if v_booking.status<>'booked' or v_booking.checked_in_at is not null then raise exception 'لا يمكن تسجيل الحضور الآن'; end if;
    update public.maaref_temp_courier_bookings set checked_in_at=now(),actual_start_latitude=p_latitude,actual_start_longitude=p_longitude,status='active',updated_at=now() where id=p_booking_id;
  else
    if v_booking.status<>'active' or v_booking.checked_in_at is null or v_booking.checked_out_at is not null then raise exception 'لا يمكن تسجيل الانصراف الآن'; end if;
    update public.maaref_temp_courier_bookings set checked_out_at=now(),actual_end_latitude=p_latitude,actual_end_longitude=p_longitude,status='completed',updated_at=now() where id=p_booking_id;
  end if;
  insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
  values(p_booking_id,auth.uid(),p_action,jsonb_build_object('latitude',p_latitude,'longitude',p_longitude,'note',left(coalesce(p_note,''),500)));
  return jsonb_build_object('status',case when p_action='check_in' then 'active' else 'completed' end);
end $$;

create or replace function public.list_my_temp_courier_bookings()
returns table(
 booking_id uuid,title text,city text,area text,starts_at timestamptz,ends_at timestamptz,
 status text,requester_kind text,selected_courier_user_id uuid,selected_courier_source text,
 accepted_amount_egp numeric,work_days integer,hours_per_day numeric,work_description text,
 requester_contact_name text,requester_contact_phone text,work_address text,checked_in_at timestamptz,checked_out_at timestamptz
)
language sql stable security definer set search_path=public,auth,pg_temp as $$
 select b.id,b.title,b.city,b.area,b.starts_at,b.ends_at,b.status,b.requester_kind,b.selected_courier_user_id,b.selected_courier_source,b.accepted_amount_egp,b.work_days,b.hours_per_day,b.work_description,
  case when b.selected_courier_user_id=auth.uid() then b.requester_contact_name else b.requester_contact_name end,
  case when b.selected_courier_user_id=auth.uid() then b.requester_contact_phone else b.requester_contact_phone end,
  case when b.selected_courier_user_id=auth.uid() then b.work_address else b.work_address end,
  b.checked_in_at,b.checked_out_at
 from public.maaref_temp_courier_bookings b
 where auth.uid() is not null and (
   b.requester_user_id=auth.uid() or b.selected_courier_user_id=auth.uid()
   or exists(select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))
 )
 order by b.created_at desc
$$;

create or replace function public.list_temp_courier_booking_applications(p_booking_id uuid)
returns table(application_id uuid,courier_user_id uuid,courier_name text,courier_source text,courier_organization_id uuid,proposed_amount_egp numeric,message text,status text,created_at timestamptz)
language sql stable security definer set search_path=public,auth,pg_temp as $$
 select a.id,a.courier_user_id,
   coalesce(p.display_name,cp.display_name,'مندوب معارف'),
   a.courier_source,a.courier_organization_id,a.proposed_amount_egp,a.message,a.status,a.created_at
 from public.maaref_temp_courier_applications a
 join public.maaref_temp_courier_bookings b on b.id=a.booking_id
 left join public.platform_courier_profiles p on p.user_id=a.courier_user_id
 left join public.delivery_courier_profiles cp on cp.courier_user_id=a.courier_user_id and cp.organization_id=a.courier_organization_id
 where p_booking_id=b.id and (
   b.requester_user_id=auth.uid()
   or exists(select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))
 )
 order by a.created_at asc
$$;

revoke all on function public.maaref_temp_courier_is_requester(uuid,uuid) from public,anon,authenticated;
revoke all on function public.create_temp_courier_booking(uuid,text,text,text,text,text,timestamptz,timestamptz,integer,numeric,text,numeric,text,text,text,text) from public,anon;
revoke all on function public.list_available_temp_courier_bookings() from public,anon;
revoke all on function public.apply_for_temp_courier_booking(uuid,numeric,text) from public,anon;
revoke all on function public.respond_temp_courier_application(uuid,text,numeric,jsonb) from public,anon;
revoke all on function public.record_temp_courier_attendance(uuid,text,double precision,double precision,text) from public,anon;
revoke all on function public.list_my_temp_courier_bookings() from public,anon;
revoke all on function public.list_temp_courier_booking_applications(uuid) from public,anon;
grant execute on function public.create_temp_courier_booking(uuid,text,text,text,text,text,timestamptz,timestamptz,integer,numeric,text,numeric,text,text,text,text) to authenticated;
grant execute on function public.list_available_temp_courier_bookings() to authenticated;
grant execute on function public.apply_for_temp_courier_booking(uuid,numeric,text) to authenticated;
grant execute on function public.respond_temp_courier_application(uuid,text,numeric,jsonb) to authenticated;
grant execute on function public.record_temp_courier_attendance(uuid,text,double precision,double precision,text) to authenticated;
grant execute on function public.list_my_temp_courier_bookings() to authenticated;
grant execute on function public.list_temp_courier_booking_applications(uuid) to authenticated;
