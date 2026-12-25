
create table if not exists public.courier_registration_codes (
 id uuid primary key default gen_random_uuid(),
 code_hash text not null unique,
 courier_source text not null check (courier_source in ('company','platform')),
 organization_id uuid references public.organizations(id) on delete cascade,
 created_by uuid not null references auth.users(id),
 expires_at timestamptz not null default (now() + interval '14 days'),
 used_by uuid references auth.users(id),
 used_at timestamptz,
 created_at timestamptz not null default now(),
 constraint courier_registration_code_scope check (
  (courier_source='company' and organization_id is not null) or
  (courier_source='platform' and organization_id is null)
 )
);
alter table public.courier_registration_codes enable row level security;
revoke all on public.courier_registration_codes from anon, authenticated;

create table if not exists public.courier_start_assignments (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null unique references auth.users(id) on delete cascade,
 courier_source text not null check (courier_source in ('company','platform')),
 organization_id uuid references public.organizations(id) on delete cascade,
 place_label text not null default 'نقطة بدء العمل',
 latitude double precision not null check(latitude between -90 and 90),
 longitude double precision not null check(longitude between -180 and 180),
 radius_m integer not null default 100 check(radius_m between 25 and 500),
 start_time time not null default '09:00',
 active_from date not null,
 active_until date not null,
 is_active boolean not null default true,
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 constraint courier_start_assignment_dates check(active_until >= active_from),
 constraint courier_start_assignment_scope check (
  (courier_source='company' and organization_id is not null) or
  (courier_source='platform' and organization_id is null)
 )
);
alter table public.courier_start_assignments enable row level security;
revoke all on public.courier_start_assignments from anon, authenticated;

create table if not exists public.courier_start_attendance (
 id uuid primary key default gen_random_uuid(),
 assignment_id uuid not null references public.courier_start_assignments(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 work_date date not null,
 checked_in_at timestamptz not null default now(),
 latitude double precision not null,
 longitude double precision not null,
 accuracy_m double precision,
 distance_m double precision not null,
 status text not null default 'present' check(status in ('present','late')),
 unique(assignment_id,work_date)
);
alter table public.courier_start_attendance enable row level security;
revoke all on public.courier_start_attendance from anon, authenticated;

create table if not exists public.courier_start_reminder_log (
 id uuid primary key default gen_random_uuid(),
 assignment_id uuid not null references public.courier_start_assignments(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 work_date date not null,
 created_at timestamptz not null default now(),
 unique(assignment_id,work_date)
);
alter table public.courier_start_reminder_log enable row level security;
revoke all on public.courier_start_reminder_log from anon, authenticated;

create or replace function private.claim_courier_registration_code_on_signup()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
 v_code text;
 v_hash text;
 v_source text;
 v_org uuid;
 v_phone text;
 v_display text;
begin
 if coalesce(new.raw_user_meta_data->>'account_type','') <> 'courier' then
  return new;
 end if;
 v_code := upper(regexp_replace(coalesce(new.raw_user_meta_data->>'courier_invite_code',''), '\\s+', '', 'g'));
 if length(v_code) < 8 or length(v_code) > 64 then
  raise exception 'كود تسجيل المندوب مطلوب وصالح' using errcode='22023';
 end if;
 v_hash := md5(v_code);
 select c.courier_source,c.organization_id into v_source,v_org
 from public.courier_registration_codes c
 where c.code_hash=v_hash and c.used_at is null and c.expires_at>now()
 for update;
 if v_source is null then
  raise exception 'كود التسجيل غير صحيح أو منتهي أو سبق استخدامه' using errcode='22023';
 end if;
 v_phone := left(trim(coalesce(new.raw_user_meta_data->>'phone','')),30);
 v_display := left(coalesce(nullif(split_part(coalesce(new.email,''),'@',1),''),'مندوب معارف'),120);
 if v_source='company' then
  if not exists(select 1 from public.organizations o where o.id=v_org and o.account_type='delivery_company') then
   raise exception 'الشركة المرتبطة بكود التسجيل غير متاحة';
  end if;
  insert into public.memberships(organization_id,user_id,member_role)
  values(v_org,new.id,'staff') on conflict do nothing;
  insert into public.delivery_courier_profiles(organization_id,courier_user_id,display_name,phone)
  values(v_org,new.id,v_display,v_phone) on conflict do nothing;
  insert into public.delivery_courier_presence(organization_id,user_id,is_available)
  values(v_org,new.id,false) on conflict do nothing;
 else
  insert into public.platform_courier_profiles(user_id,display_name,phone,vehicle_type,service_areas)
  values(new.id,v_display,v_phone,'غير محدد','{}'::text[]) on conflict(user_id) do nothing;
  insert into public.platform_courier_presence(user_id,is_available,location_permission)
  values(new.id,false,'unknown') on conflict(user_id) do nothing;
 end if;
 update public.courier_registration_codes
 set used_by=new.id,used_at=now()
 where code_hash=v_hash and used_at is null;
 return new;
end;
$$;

drop trigger if exists on_auth_user_zz_claim_courier_registration_code on auth.users;
create trigger on_auth_user_zz_claim_courier_registration_code
after insert on auth.users
for each row execute function private.claim_courier_registration_code_on_signup();

create or replace function public.create_courier_registration_code(
 p_source text,
 p_organization_id uuid default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare v_code text; v_org uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source='platform' then
  if not private.is_platform_admin() or p_organization_id is not null then
   raise exception 'صلاحية إدارة المنصة مطلوبة لإنشاء كود مندوب حر' using errcode='42501';
  end if;
 elsif p_source='company' then
  if p_organization_id is null or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
   raise exception 'صلاحية إدارة شركة التوصيل مطلوبة' using errcode='42501';
  end if;
  select id into v_org from public.organizations where id=p_organization_id and account_type='delivery_company';
  if v_org is null then raise exception 'شركة التوصيل غير موجودة'; end if;
 else
  raise exception 'نوع كود التسجيل غير صالح';
 end if;
 v_code := 'MRF-' || upper(encode(extensions.gen_random_bytes(10),'hex'));
 insert into public.courier_registration_codes(code_hash,courier_source,organization_id,created_by,expires_at)
 values(md5(v_code),p_source,p_organization_id,auth.uid(),now()+interval '14 days');
 return v_code;
end;
$$;

create or replace function public.admin_list_delivery_companies_for_courier_setup()
returns table(organization_id uuid, organization_name text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
 end if;
 return query select o.id,o.name from public.organizations o
 where o.account_type='delivery_company' order by o.name;
end;
$$;

create or replace function public.admin_assign_courier_start_location(
 p_user_id uuid,
 p_source text,
 p_organization_id uuid,
 p_place_label text,
 p_latitude double precision,
 p_longitude double precision,
 p_radius_m integer default 100,
 p_start_time time default '09:00'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
 end if;
 if p_user_id is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180
    or p_radius_m not between 25 and 500 or p_start_time is null then
  raise exception 'بيانات نقطة بداية العمل غير صحيحة';
 end if;
 if p_source='company' then
  if p_organization_id is null or not exists(
   select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
   where m.user_id=p_user_id and m.organization_id=p_organization_id and m.member_role='staff' and o.account_type='delivery_company'
  ) then raise exception 'المندوب ليس عضوًا في شركة التوصيل المحددة'; end if;
 elsif p_source='platform' then
  if p_organization_id is not null or not exists(select 1 from public.platform_courier_profiles p where p.user_id=p_user_id) then
   raise exception 'ملف مندوب معارف الحر غير موجود';
  end if;
 else raise exception 'مصدر المندوب غير صحيح';
 end if;
 insert into public.courier_start_assignments(
  user_id,courier_source,organization_id,place_label,latitude,longitude,radius_m,start_time,active_from,active_until,is_active,created_by,updated_at
 ) values (
  p_user_id,p_source,p_organization_id,coalesce(nullif(trim(p_place_label),''),'نقطة بدء العمل'),
  p_latitude,p_longitude,p_radius_m,p_start_time,v_today,v_today+6,true,auth.uid(),now()
 )
 on conflict(user_id) do update set courier_source=excluded.courier_source,organization_id=excluded.organization_id,
  place_label=excluded.place_label,latitude=excluded.latitude,longitude=excluded.longitude,radius_m=excluded.radius_m,
  start_time=excluded.start_time,active_from=excluded.active_from,active_until=excluded.active_until,
  is_active=true,created_by=auth.uid(),updated_at=now()
 returning id into v_id;
 perform private.queue_maaref_notification(
  p_user_id,'courier_start_assignment:'||v_id::text||':'||v_today::text,'courier_shift',
  'تم تحديد نقطة بداية عملك',
  'نقطة البداية: '||coalesce(nullif(trim(p_place_label),''),'نقطة بدء العمل')||'. صلاحية التكليف 7 أيام. موعد الوردية اليومي '||to_char(p_start_time,'HH24:MI')||'.',
  'courier.html',jsonb_build_object('assignment_id',v_id,'latitude',p_latitude,'longitude',p_longitude,'radius_m',p_radius_m)
 );
 return v_id;
end;
$$;

create or replace function public.admin_list_courier_start_assignments()
returns table(
 assignment_id uuid,user_id uuid,courier_email text,courier_name text,courier_source text,
 organization_name text,place_label text,latitude double precision,longitude double precision,
 radius_m integer,start_time time,active_from date,active_until date,is_active boolean,
 today_checked_in boolean,last_checkin_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
 end if;
 return query
 select a.id,a.user_id,u.email::text,
  coalesce(nullif(cp.display_name,''),nullif(pp.display_name,''),nullif(pr.full_name,''),u.email::text),
  a.courier_source,o.name,a.place_label,a.latitude,a.longitude,a.radius_m,a.start_time,a.active_from,a.active_until,a.is_active,
  exists(select 1 from public.courier_start_attendance atn where atn.assignment_id=a.id and atn.work_date=(now() at time zone 'Africa/Cairo')::date),
  (select atn.checked_in_at from public.courier_start_attendance atn where atn.assignment_id=a.id and atn.work_date=(now() at time zone 'Africa/Cairo')::date limit 1)
 from public.courier_start_assignments a
 join auth.users u on u.id=a.user_id
 left join public.organizations o on o.id=a.organization_id
 left join public.delivery_courier_profiles cp on cp.organization_id=a.organization_id and cp.courier_user_id=a.user_id
 left join public.platform_courier_profiles pp on pp.user_id=a.user_id
 left join public.profiles pr on pr.id=a.user_id
 order by a.is_active desc,a.active_until,a.start_time;
end;
$$;

create or replace function public.get_my_courier_start_assignment()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_assignment public.courier_start_assignments%rowtype; v_today date := (now() at time zone 'Africa/Cairo')::date; v_attendance jsonb;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 select * into v_assignment from public.courier_start_assignments
 where user_id=auth.uid() and is_active and v_today between active_from and active_until
 order by updated_at desc limit 1;
 if v_assignment.id is null then return jsonb_build_object('assigned',false); end if;
 select jsonb_build_object('checked_in',true,'checked_in_at',a.checked_in_at,'distance_m',a.distance_m,'status',a.status)
 into v_attendance from public.courier_start_attendance a
 where a.assignment_id=v_assignment.id and a.work_date=v_today;
 return jsonb_build_object(
  'assigned',true,'assignment',jsonb_build_object(
   'id',v_assignment.id,'source',v_assignment.courier_source,'organization_id',v_assignment.organization_id,
   'place_label',v_assignment.place_label,'latitude',v_assignment.latitude,'longitude',v_assignment.longitude,
   'radius_m',v_assignment.radius_m,'start_time',v_assignment.start_time,
   'active_from',v_assignment.active_from,'active_until',v_assignment.active_until
  ),'attendance',coalesce(v_attendance,'{"checked_in":false}'::jsonb)
 );
end;
$$;

create or replace function public.check_courier_start_location(
 p_latitude double precision,
 p_longitude double precision,
 p_accuracy_m double precision default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
 v_assignment public.courier_start_assignments%rowtype;
 v_today date := (now() at time zone 'Africa/Cairo')::date;
 v_distance double precision;
 v_new_id uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'إحداثيات الموقع غير صحيحة'; end if;
 if p_accuracy_m is not null and p_accuracy_m>100 then raise exception 'دقة تحديد الموقع ضعيفة. حاول مرة أخرى من مكان مفتوح'; end if;
 select * into v_assignment from public.courier_start_assignments
 where user_id=auth.uid() and is_active and v_today between active_from and active_until
 for update;
 if v_assignment.id is null then raise exception 'لا يوجد تكليف نقطة بداية عمل ساري لهذا الأسبوع'; end if;
 v_distance := 6371000 * acos(least(1,greatest(-1,
  sin(radians(v_assignment.latitude))*sin(radians(p_latitude))+
  cos(radians(v_assignment.latitude))*cos(radians(p_latitude))*cos(radians(p_longitude-v_assignment.longitude))
 )));
 if v_distance>v_assignment.radius_m then
  return jsonb_build_object('ok',false,'reason','outside_geofence','distance_m',round(v_distance::numeric),'radius_m',v_assignment.radius_m,
   'message','أنت خارج نطاق نقطة البداية المحددة. اقترب من الموقع ثم أعد المحاولة.');
 end if;
 insert into public.courier_start_attendance(assignment_id,user_id,work_date,latitude,longitude,accuracy_m,distance_m,status)
 values(v_assignment.id,auth.uid(),v_today,p_latitude,p_longitude,p_accuracy_m,v_distance,
  case when (now() at time zone 'Africa/Cairo')::time > v_assignment.start_time then 'late' else 'present' end)
 on conflict(assignment_id,work_date) do nothing returning id into v_new_id;
 if v_new_id is null then
  return jsonb_build_object('ok',true,'already_checked_in',true,'message','تم تسجيل حضورك اليوم بالفعل.');
 end if;
 return jsonb_build_object('ok',true,'already_checked_in',false,'distance_m',round(v_distance::numeric),'message','تم تسجيل حضورك من نقطة البداية بنجاح.');
end;
$$;

create or replace function public.process_courier_start_reminders()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare r record; v_count integer:=0; v_local timestamp without time zone;
begin
 v_local := now() at time zone 'Africa/Cairo';
 for r in
  select a.id,a.user_id,a.place_label,a.start_time,a.radius_m
  from public.courier_start_assignments a
  where a.is_active and v_local::date between a.active_from and a.active_until
   and v_local::time >= (a.start_time - interval '10 minutes')
   and v_local::time < a.start_time
   and not exists(select 1 from public.courier_start_reminder_log l where l.assignment_id=a.id and l.work_date=v_local::date)
 loop
  insert into public.courier_start_reminder_log(assignment_id,user_id,work_date)
  values(r.id,r.user_id,v_local::date) on conflict do nothing;
  if found then
   perform private.queue_maaref_notification(
    r.user_id,'courier_start_reminder:'||r.id::text||':'||v_local::date::text,'courier_shift',
    'تنبيه: باقي 10 دقائق على بداية الوردية',
    'يجب التواجد الآن في نقطة البداية: '||r.place_label||'. سيتم تسجيل الحضور من نفس الموقع المحدد.',
    'courier.html',jsonb_build_object('assignment_id',r.id,'radius_m',r.radius_m,'start_time',r.start_time)
   );
   v_count:=v_count+1;
  end if;
 end loop;
 return v_count;
end;
$$;

revoke all on function public.create_courier_registration_code(text,uuid) from public,anon;
grant execute on function public.create_courier_registration_code(text,uuid) to authenticated;
revoke all on function public.admin_list_delivery_companies_for_courier_setup() from public,anon;
grant execute on function public.admin_list_delivery_companies_for_courier_setup() to authenticated;
revoke all on function public.admin_assign_courier_start_location(uuid,text,uuid,text,double precision,double precision,integer,time) from public,anon;
grant execute on function public.admin_assign_courier_start_location(uuid,text,uuid,text,double precision,double precision,integer,time) to authenticated;
revoke all on function public.admin_list_courier_start_assignments() from public,anon;
grant execute on function public.admin_list_courier_start_assignments() to authenticated;
revoke all on function public.get_my_courier_start_assignment() from public,anon;
grant execute on function public.get_my_courier_start_assignment() to authenticated;
revoke all on function public.check_courier_start_location(double precision,double precision,double precision) from public,anon;
grant execute on function public.check_courier_start_location(double precision,double precision,double precision) to authenticated;
revoke all on function public.process_courier_start_reminders() from public,anon,authenticated;

select cron.schedule(
 'maaref-courier-start-reminders-every-minute',
 '* * * * *',
 'select public.process_courier_start_reminders();'
);
