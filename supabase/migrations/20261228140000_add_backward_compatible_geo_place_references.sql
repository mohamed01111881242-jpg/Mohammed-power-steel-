-- Additive, backward-compatible place IDs beside legacy city/area text.
-- Existing text is preserved; no catalog rows are activated or rewritten.
alter table if exists public.profiles add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.organizations add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.service_requests add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.city_service_requests add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.delivery_service_areas add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.platform_courier_presence add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.delivery_courier_presence add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.bus_routes add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.bus_fare_rules add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.bus_driver_profiles add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.bus_route_stops add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;
alter table if exists public.courier_operating_zones add column if not exists geo_city_place_id uuid references public.geo_places(id) on delete restrict;

create or replace function private.validate_egypt_geo_place_reference()
returns trigger language plpgsql set search_path=''
as $validate$ 
declare v_place_id uuid; v_country text; v_active boolean;
begin
  v_place_id := nullif(to_jsonb(new)->>tg_argv[0],'')::uuid;
  if v_place_id is null then return new; end if;
  select country_iso3,is_active into v_country,v_active
  from public.geo_places where id=v_place_id;
  if not found or v_country<>'EGY' or not v_active then
    raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514';
  end if;
  return new;
end;
$validate$;
revoke all on function private.validate_egypt_geo_place_reference() from public,anon,authenticated;

do $trigger_loop$
declare v_table text;
begin
  foreach v_table in array array[
    'profiles','organizations','service_requests','city_service_requests',
    'delivery_service_areas','platform_courier_presence','delivery_courier_presence',
    'bus_routes','bus_route_stops','bus_fare_rules','bus_driver_profiles','courier_operating_zones'
  ] loop
    if to_regclass('public.'||v_table) is not null then
      execute format('drop trigger if exists validate_egypt_geo_place_reference on public.%I',v_table);
      execute format(
        'create trigger validate_egypt_geo_place_reference before insert or update of geo_city_place_id on public.%I for each row execute function private.validate_egypt_geo_place_reference(%L)',
        v_table,'geo_city_place_id'
      );
    end if;
  end loop;
end;
$trigger_loop$;

-- Bus driver operating areas keep their legacy label beside a canonical city/place ID.
create or replace function public.bus_register_driver(
  p_full_name text,p_phone text,p_vehicle_type text,p_plate_number text,
  p_vehicle_color text,p_vehicle_seats integer,p_service_area text,
  p_geo_city_place_id uuid
)
returns jsonb language plpgsql security definer set search_path=''
as $bus_driver_geo$
declare v_uid uuid:=(select auth.uid()); v_row public.bus_driver_profiles; v_place_name text;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  if length(trim(coalesce(p_full_name,'')))<3 or length(trim(coalesce(p_phone,'')))<8
     or length(trim(coalesce(p_plate_number,'')))<3
     or coalesce(p_vehicle_seats,0)<1 or p_vehicle_seats>50 then
    raise exception 'راجع الاسم ورقم الهاتف وبيانات السيارة وعدد المقاعد';
  end if;
  if p_geo_city_place_id is not null then
    select coalesce(nullif(trim(display_name_ar),''),display_name)
      into v_place_name
    from public.geo_places
    where id=p_geo_city_place_id and country_iso3='EGY'
      and admin_level in ('ADM1','ADM2') and is_active;
    if not found then raise exception 'منطقة تشغيل السائق غير معتمدة' using errcode='23514'; end if;
    if trim(coalesce(p_service_area,''))<>v_place_name then
      raise exception 'اسم منطقة التشغيل لا يطابق المكان الجغرافي المختار' using errcode='23514';
    end if;
  end if;
  insert into public.bus_driver_profiles(
    user_id,full_name,phone,vehicle_type,plate_number,vehicle_color,
    vehicle_seats,service_area,geo_city_place_id
  ) values(
    v_uid,trim(p_full_name),trim(p_phone),
    coalesce(nullif(trim(p_vehicle_type),''),'ميكروباص'),
    trim(p_plate_number),nullif(trim(p_vehicle_color),''),
    p_vehicle_seats,coalesce(nullif(trim(p_service_area),''),'العبور الجديدة'),
    p_geo_city_place_id
  )
  on conflict(user_id) do update set
    full_name=excluded.full_name,phone=excluded.phone,
    vehicle_type=excluded.vehicle_type,plate_number=excluded.plate_number,
    vehicle_color=excluded.vehicle_color,vehicle_seats=excluded.vehicle_seats,
    service_area=excluded.service_area,geo_city_place_id=excluded.geo_city_place_id,
    updated_at=now();
  select * into v_row from public.bus_driver_profiles where user_id=v_uid;
  return jsonb_build_object('ok',true,'approval_status',v_row.approval_status,
    'message',case when v_row.approval_status='approved'
      then 'بياناتك محدثة ويمكنك فتح الرحلات'
      else 'تم استلام تسجيلك، وسيظهر لك فتح الرحلات بعد مراجعة الإدارة' end);
end;
$bus_driver_geo$;
revoke all on function public.bus_register_driver(text,text,text,text,text,integer,text,uuid) from public,anon;
grant execute on function public.bus_register_driver(text,text,text,text,text,integer,text,uuid) to authenticated;

-- Preserve old seven-argument callers, clearing a place ID if they replace the free-text area.
create or replace function public.bus_register_driver(
  p_full_name text,p_phone text,p_vehicle_type text,p_plate_number text,
  p_vehicle_color text,p_vehicle_seats integer,p_service_area text default 'العبور الجديدة'
)
returns jsonb language sql security definer set search_path=''
as $bus_driver_legacy$
  select public.bus_register_driver(
    p_full_name,p_phone,p_vehicle_type,p_plate_number,p_vehicle_color,
    p_vehicle_seats,p_service_area,null::uuid
  );
$bus_driver_legacy$;
revoke all on function public.bus_register_driver(text,text,text,text,text,integer,text) from public,anon;
grant execute on function public.bus_register_driver(text,text,text,text,text,integer,text) to authenticated;

-- Bus fare rules keep their legacy service_area label while storing a canonical place ID.
create or replace function public.bus_admin_upsert_fare_rule(
  p_id uuid,
  p_service_area text,
  p_route_label text,
  p_vehicle_type text,
  p_fare_per_seat numeric,
  p_booking_fee numeric,
  p_is_active boolean,
  p_geo_city_place_id uuid
)
returns uuid
language plpgsql security definer set search_path=''
as $bus_geo_fare$
declare
  v_id uuid;
  v_place_name text;
begin
  if not private.is_platform_admin() then
    raise exception 'غير مصرح للإدارة' using errcode='42501';
  end if;
  if length(trim(coalesce(p_service_area,'')))<2
     or length(trim(coalesce(p_route_label,'')))<2
     or length(trim(coalesce(p_vehicle_type,'')))<2 then
    raise exception 'أكمل المنطقة وخط السير ونوع العربية';
  end if;
  if p_fare_per_seat is null or p_fare_per_seat<1
     or p_booking_fee is null or p_booking_fee<0 then
    raise exception 'السعر أو الرسوم غير صحيحة';
  end if;
  if p_geo_city_place_id is not null then
    select coalesce(nullif(trim(display_name_ar),''),display_name)
      into v_place_name
    from public.geo_places
    where id=p_geo_city_place_id
      and country_iso3='EGY'
      and admin_level in ('ADM1','ADM2')
      and is_active;
    if not found then
      raise exception 'منطقة التشغيل الجغرافية غير معتمدة' using errcode='23514';
    end if;
    if trim(p_service_area)<>v_place_name then
      raise exception 'اسم منطقة التشغيل لا يطابق المكان الجغرافي المختار' using errcode='23514';
    end if;
  end if;
  if p_id is null then
    insert into public.bus_fare_rules(
      service_area,route_label,vehicle_type,fare_per_seat,booking_fee,
      is_active,updated_by,geo_city_place_id
    ) values (
      trim(p_service_area),trim(p_route_label),trim(p_vehicle_type),
      p_fare_per_seat,p_booking_fee,coalesce(p_is_active,true),auth.uid(),
      p_geo_city_place_id
    )
    on conflict(service_area,route_label,vehicle_type) do update
      set fare_per_seat=excluded.fare_per_seat,
          booking_fee=excluded.booking_fee,
          is_active=excluded.is_active,
          updated_by=auth.uid(),
          updated_at=now(),
          geo_city_place_id=excluded.geo_city_place_id
    returning id into v_id;
  else
    update public.bus_fare_rules
    set service_area=trim(p_service_area),
        route_label=trim(p_route_label),
        vehicle_type=trim(p_vehicle_type),
        fare_per_seat=p_fare_per_seat,
        booking_fee=p_booking_fee,
        is_active=coalesce(p_is_active,true),
        updated_by=auth.uid(),
        updated_at=now(),
        geo_city_place_id=p_geo_city_place_id
    where id=p_id returning id into v_id;
    if v_id is null then raise exception 'تعريفة السعر غير موجودة'; end if;
  end if;
  update public.bus_routes
  set geo_city_place_id=p_geo_city_place_id,
      service_area=trim(p_service_area),
      updated_at=now()
  where fare_rule_id=v_id;
  update public.bus_routes
  set service_area=trim(p_service_area),
      geo_city_place_id=p_geo_city_place_id,
      updated_at=now()
  where fare_rule_id=v_id;
  return v_id;
end;
$bus_geo_fare$;
revoke all on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean,uuid) from public,anon;
grant execute on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean,uuid) to authenticated;

-- Keep older seven-argument callers compatible without leaving a stale canonical place reference.
create or replace function public.bus_admin_upsert_fare_rule(
  p_id uuid,
  p_service_area text,
  p_route_label text,
  p_vehicle_type text,
  p_fare_per_seat numeric,
  p_booking_fee numeric default 0,
  p_is_active boolean default true
)
returns uuid
language sql security definer set search_path=''
as $bus_geo_legacy$
  select public.bus_admin_upsert_fare_rule(
    p_id,p_service_area,p_route_label,p_vehicle_type,
    p_fare_per_seat,p_booking_fee,p_is_active,null::uuid
  );
$bus_geo_legacy$;
revoke all on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean) from public,anon;
grant execute on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean) to authenticated;

-- Preserve the original seven-argument RPC contract for existing clients.
create or replace function public.bus_admin_upsert_fare_rule(
  p_id uuid,p_service_area text,p_route_label text,p_vehicle_type text,
  p_fare_per_seat numeric,p_booking_fee numeric default 0,p_is_active boolean default true
)
returns uuid
language plpgsql security definer set search_path=''
as $bus_geo_fare_legacy$
declare v_existing_geo_id uuid;
begin
  if p_id is not null then
    select geo_city_place_id into v_existing_geo_id
    from public.bus_fare_rules where id=p_id;
  end if;
  return public.bus_admin_upsert_fare_rule(
    p_id,p_service_area,p_route_label,p_vehicle_type,p_fare_per_seat,
    p_booking_fee,p_is_active,v_existing_geo_id
  );
end;
$bus_geo_fare_legacy$;
revoke all on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean) from public,anon;
grant execute on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean) to authenticated;

-- Preserve the legacy seven-argument fare RPC for older clients while clearing stale IDs
-- when a caller changes the free-text service area.
create or replace function public.bus_admin_upsert_fare_rule(
  p_id uuid,
  p_service_area text,
  p_route_label text,
  p_vehicle_type text,
  p_fare_per_seat numeric,
  p_booking_fee numeric default 0,
  p_is_active boolean default true
)
returns uuid
language plpgsql security definer set search_path=''
as $bus_legacy_fare$
declare
  v_id uuid;
  v_old_service_area text;
  v_geo_place_id uuid;
begin
  if not private.is_platform_admin() then
    raise exception 'غير مصرح للإدارة' using errcode='42501';
  end if;
  if length(trim(coalesce(p_service_area,'')))<2
     or length(trim(coalesce(p_route_label,'')))<2
     or length(trim(coalesce(p_vehicle_type,'')))<2 then
    raise exception 'أكمل المنطقة وخط السير ونوع العربية';
  end if;
  if p_fare_per_seat is null or p_fare_per_seat<1
     or p_booking_fee is null or p_booking_fee<0 then
    raise exception 'السعر أو الرسوم غير صحيحة';
  end if;
  if p_id is null then
    insert into public.bus_fare_rules(
      service_area,route_label,vehicle_type,fare_per_seat,booking_fee,
      is_active,updated_by,geo_city_place_id
    ) values (
      trim(p_service_area),trim(p_route_label),trim(p_vehicle_type),
      p_fare_per_seat,p_booking_fee,coalesce(p_is_active,true),auth.uid(),null
    )
    on conflict(service_area,route_label,vehicle_type) do update
      set fare_per_seat=excluded.fare_per_seat,
          booking_fee=excluded.booking_fee,
          is_active=excluded.is_active,
          updated_by=auth.uid(),
          updated_at=now()
    returning id,geo_city_place_id into v_id,v_geo_place_id;
  else
    select service_area into v_old_service_area
    from public.bus_fare_rules where id=p_id for update;
    if not found then raise exception 'تعريفة السعر غير موجودة'; end if;
    update public.bus_fare_rules
    set service_area=trim(p_service_area),
        route_label=trim(p_route_label),
        vehicle_type=trim(p_vehicle_type),
        fare_per_seat=p_fare_per_seat,
        booking_fee=p_booking_fee,
        is_active=coalesce(p_is_active,true),
        updated_by=auth.uid(),
        updated_at=now(),
        geo_city_place_id=case
          when v_old_service_area=trim(p_service_area) then geo_city_place_id
          else null
        end
    where id=p_id
    returning id,geo_city_place_id into v_id,v_geo_place_id;
  end if;
  update public.bus_routes
  set service_area=trim(p_service_area),
      geo_city_place_id=v_geo_place_id,
      updated_at=now()
  where fare_rule_id=v_id;
  return v_id;
end;
$bus_legacy_fare$;
revoke all on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean) from public,anon;
grant execute on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean) to authenticated;

-- Normalized many-to-many coverage tables. Legacy text[] values remain untouched.
do $$
begin
  if to_regclass('public.platform_courier_profiles') is not null then
    execute $ddl$
      create table if not exists public.platform_courier_service_area_places(
        user_id uuid not null references public.platform_courier_profiles(user_id) on delete cascade,
        geo_place_id uuid not null references public.geo_places(id) on delete restrict,
        created_at timestamptz not null default now(),
        primary key(user_id,geo_place_id)
      )
    $ddl$;
    execute 'create index if not exists platform_courier_service_area_places_place_idx on public.platform_courier_service_area_places(geo_place_id,user_id)';
    execute 'alter table public.platform_courier_service_area_places enable row level security';
    execute 'revoke all on public.platform_courier_service_area_places from public,anon,authenticated';
  end if;
  if to_regclass('public.delivery_courier_profiles') is not null then
    execute $ddl$
      create table if not exists public.company_courier_service_area_places(
        organization_id uuid not null,
        courier_user_id uuid not null,
        geo_place_id uuid not null references public.geo_places(id) on delete restrict,
        created_at timestamptz not null default now(),
        primary key(organization_id,courier_user_id,geo_place_id),
        foreign key(organization_id,courier_user_id)
          references public.delivery_courier_profiles(organization_id,courier_user_id) on delete cascade
      )
    $ddl$;
    execute 'create index if not exists company_courier_service_area_places_place_idx on public.company_courier_service_area_places(geo_place_id,organization_id,courier_user_id)';
    execute 'alter table public.company_courier_service_area_places enable row level security';
    execute 'revoke all on public.company_courier_service_area_places from public,anon,authenticated';
  end if;
end;
$$;

comment on column public.organizations.geo_city_place_id is 'Optional approved Egypt geo_places reference; legacy city text remains available.';
comment on column public.service_requests.geo_city_place_id is 'Optional approved Egypt geo_places reference; legacy city text remains available.';
comment on column public.delivery_service_areas.geo_city_place_id is 'Optional approved Egypt geo_places reference; legacy city/district text remains available.';

-- CI validates this additive migration on disposable PostgreSQL only.

-- Narrow authenticated RPC: a requester may attach a selected place only to their own open request.
create or replace function public.set_my_service_request_geo_place(p_request_id uuid,p_geo_place_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_owner uuid; v_status text;
begin
  if v_uid is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select created_by,status into v_owner,v_status
  from public.service_requests where id=p_request_id for update;
  if not found or v_owner<>v_uid or v_status not in ('draft','open') then
    raise exception 'لا يمكن ربط المكان بهذا الطلب' using errcode='42501';
  end if;
  if not exists(select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active) then
    raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514';
  end if;
  update public.service_requests set geo_city_place_id=p_geo_place_id where id=p_request_id;
  return true;
end;
$$;
revoke all on function public.set_my_service_request_geo_place(uuid,uuid) from public,anon;
grant execute on function public.set_my_service_request_geo_place(uuid,uuid) to authenticated;

create or replace function private.sync_bus_route_geo_place_from_fare_rule()
returns trigger language plpgsql security definer set search_path=''
as $route_geo$
begin
  select f.geo_city_place_id,f.service_area into new.geo_city_place_id,new.service_area
  from public.bus_fare_rules f where f.id=new.fare_rule_id;
  return new;
end;
$route_geo$;
revoke all on function private.sync_bus_route_geo_place_from_fare_rule() from public,anon,authenticated;
do $route_geo_trigger$
begin
  if to_regclass('public.bus_routes') is not null and to_regclass('public.bus_fare_rules') is not null then
    execute 'drop trigger if exists sync_bus_route_geo_place_from_fare_rule on public.bus_routes';
    execute 'create trigger sync_bus_route_geo_place_from_fare_rule before insert or update of fare_rule_id on public.bus_routes for each row execute function private.sync_bus_route_geo_place_from_fare_rule()';
  end if;
end;
$route_geo_trigger$;

-- GPS-derived city resolution for courier presence. Text and place ID update together only
-- when a validated active boundary actually contains the reported coordinates.
create or replace function private.sync_presence_city_from_gps()
returns trigger language plpgsql security definer set search_path=''
as $gps_fn$
declare v_lat double precision; v_lng double precision; v_place uuid; v_name text;
begin
  v_lat := nullif(to_jsonb(new)->>'current_latitude','')::double precision;
  v_lng := nullif(to_jsonb(new)->>'current_longitude','')::double precision;
  if v_lat is null or v_lng is null
     or v_lat not between -90 and 90
     or v_lng not between -180 and 180 then
    new := jsonb_populate_record(new,jsonb_build_object(
      'geo_city_place_id',null,
      'current_city',null
    ));
    return new;
  end if;
  select place_id,display_name_ar into v_place,v_name
  from public.geo_resolve_place_by_point('EGY',v_lat,v_lng);
  new := jsonb_populate_record(new,jsonb_build_object(
    'geo_city_place_id',v_place,
    'current_city',case when v_place is null then null else coalesce(nullif(v_name,''),to_jsonb(new)->>'current_city') end
  ));
  return new;
end;
$gps_fn$;
revoke all on function private.sync_presence_city_from_gps() from public,anon,authenticated;

do $presence_triggers$
declare v_table text;
begin
  foreach v_table in array array['platform_courier_presence','delivery_courier_presence'] loop
    if to_regclass('public.'||v_table) is not null then
      execute format('drop trigger if exists sync_presence_city_from_gps on public.%I',v_table);
      execute format(
        'create trigger sync_presence_city_from_gps before insert or update of current_latitude,current_longitude on public.%I for each row execute function private.sync_presence_city_from_gps()',
        v_table
      );
    end if;
  end loop;
end;
$presence_triggers$;

create or replace function private.sync_bus_stop_place_from_gps()
returns trigger language plpgsql security definer set search_path=''
as $bus_stop_gps$
declare v_place uuid;
begin
  select place_id into v_place
  from public.geo_resolve_place_by_point('EGY',new.lat,new.lng);
  new.geo_city_place_id := v_place;
  return new;
end;
$bus_stop_gps$;
revoke all on function private.sync_bus_stop_place_from_gps() from public,anon,authenticated;

do $bus_stop_triggers$
begin
  if to_regclass('public.bus_route_stops') is not null then
    execute 'drop trigger if exists sync_bus_stop_place_from_gps on public.bus_route_stops';
    execute 'create trigger sync_bus_stop_place_from_gps before insert or update of lat,lng on public.bus_route_stops for each row execute function private.sync_bus_stop_place_from_gps()';
  end if;
end;
$bus_stop_triggers$;

-- Pending company applications keep their selected coverage as normalized place IDs.
do $application$ 
begin
  if to_regclass('public.delivery_company_applications') is not null then
    execute $ddl$
      create table if not exists public.delivery_company_application_service_area_places(
        application_id uuid not null references public.delivery_company_applications(id) on delete cascade,
        geo_place_id uuid not null references public.geo_places(id) on delete restrict,
        created_at timestamptz not null default now(),
        primary key(application_id,geo_place_id)
      )
    $ddl$;
    execute 'create index if not exists delivery_company_application_service_area_places_place_idx on public.delivery_company_application_service_area_places(geo_place_id,application_id)';
    execute 'alter table public.delivery_company_application_service_area_places enable row level security';
    execute 'revoke all on public.delivery_company_application_service_area_places from public,anon,authenticated';
  end if;
end;
$application$;

create or replace function public.set_my_delivery_company_application_service_area_places(p_application_id uuid,p_geo_place_ids uuid[])
returns integer language plpgsql security definer set search_path=''
as $application_fn$
declare v_uid uuid := (select auth.uid()); v_count integer;
begin
  if v_uid is null or not exists(
    select 1 from public.delivery_company_applications
    where id=p_application_id and courier_user_id=v_uid and status in ('pending','waitlisted')
  ) then raise exception 'لا يمكن تعديل مناطق طلب الانضمام' using errcode='42501'; end if;
  if coalesce(cardinality(p_geo_place_ids),0)>50 then raise exception 'عدد مناطق العمل أكبر من الحد المسموح'; end if;
  select count(distinct x) into v_count from unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x
  where not exists(select 1 from public.geo_places p where p.id=x and p.country_iso3='EGY' and p.is_active);
  if v_count>0 then raise exception 'تحتوي مناطق العمل على مكان غير معتمد' using errcode='23514'; end if;
  delete from public.delivery_company_application_service_area_places where application_id=p_application_id;
  insert into public.delivery_company_application_service_area_places(application_id,geo_place_id)
  select p_application_id,x from (select distinct unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x) s;
  get diagnostics v_count = row_count;
  return v_count;
end;
$application_fn$;
revoke all on function public.set_my_delivery_company_application_service_area_places(uuid,uuid[]) from public,anon;
grant execute on function public.set_my_delivery_company_application_service_area_places(uuid,uuid[]) to authenticated;

-- Atomic, permission-checked writes for multi-city courier coverage.
create or replace function public.set_my_platform_courier_service_area_places(p_geo_place_ids uuid[])
returns integer language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_count integer;
begin
  if v_uid is null or not exists(select 1 from public.platform_courier_profiles where user_id=v_uid) then
    raise exception 'ملف المندوب الحر غير موجود' using errcode='42501';
  end if;
  if coalesce(cardinality(p_geo_place_ids),0)>50 then raise exception 'عدد مناطق العمل أكبر من الحد المسموح'; end if;
  select count(distinct x) into v_count from unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x
  where not exists(select 1 from public.geo_places p where p.id=x and p.country_iso3='EGY' and p.is_active);
  if v_count>0 then raise exception 'تحتوي مناطق العمل على مكان غير معتمد' using errcode='23514'; end if;
  delete from public.platform_courier_service_area_places where user_id=v_uid;
  insert into public.platform_courier_service_area_places(user_id,geo_place_id)
  select v_uid,x from (select distinct unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x) s;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

create or replace function public.set_company_courier_service_area_places(p_organization_id uuid,p_courier_user_id uuid,p_geo_place_ids uuid[])
returns integer language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_count integer;
begin
  if v_uid is null or not exists(
    select 1 from public.memberships
    where organization_id=p_organization_id and user_id=v_uid and member_role in ('owner','admin','manager')
  ) then raise exception 'صلاحية إدارة الشركة مطلوبة' using errcode='42501'; end if;
  if not exists(
    select 1 from public.memberships
    where organization_id=p_organization_id and user_id=p_courier_user_id and member_role='staff'
  ) then raise exception 'المندوب ليس عضوًا في الشركة' using errcode='42501'; end if;
  if coalesce(cardinality(p_geo_place_ids),0)>50 then raise exception 'عدد مناطق العمل أكبر من الحد المسموح'; end if;
  select count(distinct x) into v_count from unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x
  where not exists(select 1 from public.geo_places p where p.id=x and p.country_iso3='EGY' and p.is_active);
  if v_count>0 then raise exception 'تحتوي مناطق العمل على مكان غير معتمد' using errcode='23514'; end if;
  delete from public.company_courier_service_area_places
  where organization_id=p_organization_id and courier_user_id=p_courier_user_id;
  insert into public.company_courier_service_area_places(organization_id,courier_user_id,geo_place_id)
  select p_organization_id,p_courier_user_id,x
  from (select distinct unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x) s;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function public.set_my_platform_courier_service_area_places(uuid[]) from public,anon;
revoke all on function public.set_company_courier_service_area_places(uuid,uuid,uuid[]) from public,anon;
grant execute on function public.set_my_platform_courier_service_area_places(uuid[]) to authenticated;
grant execute on function public.set_company_courier_service_area_places(uuid,uuid,uuid[]) to authenticated;

-- Additional scoped setters for the remaining single-city records.
alter table if exists public.delivery_handoff_details
  add column if not exists dropoff_geo_place_id uuid references public.geo_places(id) on delete restrict;

create or replace function private.sync_delivery_dropoff_place_from_gps()
returns trigger language plpgsql security definer set search_path=''
as $dropoff_gps$
declare v_lat double precision; v_lng double precision; v_place uuid;
begin
  v_lat := nullif(to_jsonb(new)->>'dropoff_latitude','')::double precision;
  v_lng := nullif(to_jsonb(new)->>'dropoff_longitude','')::double precision;
  if v_lat is null or v_lng is null then
    new := jsonb_populate_record(new,jsonb_build_object('dropoff_geo_place_id',null));
    return new;
  end if;
  select place_id into v_place from public.geo_resolve_place_by_point('EGY',v_lat,v_lng);
  new := jsonb_populate_record(new,jsonb_build_object('dropoff_geo_place_id',v_place));
  return new;
end;
$dropoff_gps$;
revoke all on function private.sync_delivery_dropoff_place_from_gps() from public,anon,authenticated;

do $dropoff_triggers$
begin
  if to_regclass('public.delivery_handoff_details') is not null then
    execute 'drop trigger if exists sync_delivery_dropoff_place_from_gps on public.delivery_handoff_details';
    execute 'create trigger sync_delivery_dropoff_place_from_gps before insert or update of dropoff_latitude,dropoff_longitude on public.delivery_handoff_details for each row execute function private.sync_delivery_dropoff_place_from_gps()';
  end if;
end;
$dropoff_triggers$;

create or replace function public.set_my_delivery_dropoff_geo_place(p_request_id uuid,p_geo_place_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $dropoff_fn$
declare v_org uuid; v_gps_place uuid;
begin
  if auth.uid() is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select organization_id into v_org from public.service_requests
  where id=p_request_id and request_type in ('food_order','delivery');
  if not found or not private.is_org_member(v_org) then
    raise exception 'صلاحية ربط مكان التسليم غير متاحة' using errcode='42501';
  end if;
  if not exists(select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active) then
    raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514';
  end if;
  select dropoff_geo_place_id into v_gps_place from public.delivery_handoff_details where request_id=p_request_id for update;
  if v_gps_place is not null and v_gps_place<>p_geo_place_id then
    raise exception 'المدينة المختارة لا تطابق الموقع المحدد على الخريطة' using errcode='23514';
  end if;
  update public.delivery_handoff_details set dropoff_geo_place_id=p_geo_place_id,updated_at=now()
  where request_id=p_request_id;
  return found;
end;
$dropoff_fn$;
revoke all on function public.set_my_delivery_dropoff_geo_place(uuid,uuid) from public,anon;
grant execute on function public.set_my_delivery_dropoff_geo_place(uuid,uuid) to authenticated;

create or replace function public.set_my_organization_geo_place(p_organization_id uuid,p_geo_place_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists(
    select 1 from public.memberships
    where organization_id=p_organization_id and user_id=auth.uid() and member_role in ('owner','admin','manager')
  ) then raise exception 'صلاحية إدارة النشاط مطلوبة' using errcode='42501'; end if;
  if not exists(select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active) then
    raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514';
  end if;
  update public.organizations set geo_city_place_id=p_geo_place_id where id=p_organization_id;
  return found;
end;
$$;

create or replace function public.set_my_profile_geo_place(p_geo_place_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  if not exists(select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active) then
    raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514';
  end if;
  update public.profiles set geo_city_place_id=p_geo_place_id where id=auth.uid();
  return found;
end;
$$;

create or replace function public.set_my_delivery_service_area_geo_place(p_area_id uuid,p_geo_place_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_org uuid;
begin
  if auth.uid() is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select organization_id into v_org from public.delivery_service_areas where id=p_area_id for update;
  if not found or not exists(select 1 from public.memberships where organization_id=v_org and user_id=auth.uid() and member_role in ('owner','admin','manager')) then
    raise exception 'صلاحية إدارة منطقة التوصيل مطلوبة' using errcode='42501';
  end if;
  if not exists(select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active) then
    raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514';
  end if;
  update public.delivery_service_areas set geo_city_place_id=p_geo_place_id where id=p_area_id;
  return true;
end;
$$;

create or replace function public.set_my_city_service_request_geo_place(p_request_id uuid,p_geo_place_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := auth.uid(); v_customer uuid; v_status text;
begin
  if v_uid is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select customer_id,status into v_customer,v_status from public.city_service_requests where id=p_request_id for update;
  if not found or v_customer<>v_uid or v_status not in ('new','reviewing') then
    raise exception 'لا يمكن ربط المكان بهذا الطلب' using errcode='42501';
  end if;
  if not exists(select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active) then
    raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514';
  end if;
  update public.city_service_requests set geo_city_place_id=p_geo_place_id where id=p_request_id;
  return true;
end;
$$;

revoke all on function public.set_my_organization_geo_place(uuid,uuid) from public,anon;
revoke all on function public.set_my_profile_geo_place(uuid) from public,anon;
revoke all on function public.set_my_delivery_service_area_geo_place(uuid,uuid) from public,anon;
revoke all on function public.set_my_city_service_request_geo_place(uuid,uuid) from public,anon;
grant execute on function public.set_my_organization_geo_place(uuid,uuid) to authenticated;
grant execute on function public.set_my_profile_geo_place(uuid) to authenticated;
grant execute on function public.set_my_delivery_service_area_geo_place(uuid,uuid) to authenticated;
grant execute on function public.set_my_city_service_request_geo_place(uuid,uuid) to authenticated;

create or replace function public.admin_set_organization_geo_place(p_organization_id uuid,p_geo_place_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  if p_geo_place_id is not null and not exists(
    select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active
  ) then raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514'; end if;
  update public.organizations set geo_city_place_id=p_geo_place_id where id=p_organization_id;
  return found;
end;
$$;
revoke all on function public.admin_set_organization_geo_place(uuid,uuid) from public,anon;
grant execute on function public.admin_set_organization_geo_place(uuid,uuid) to authenticated;

create or replace function public.admin_set_delivery_service_area_geo_place(p_area_id uuid,p_geo_place_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  if p_geo_place_id is not null and not exists(
    select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active
  ) then raise exception 'المكان الجغرافي غير موجود أو لم يعتمد بعد' using errcode='23514'; end if;
  update public.delivery_service_areas set geo_city_place_id=p_geo_place_id where id=p_area_id;
  return found;
end;
$$;
revoke all on function public.admin_set_delivery_service_area_geo_place(uuid,uuid) from public,anon;
grant execute on function public.admin_set_delivery_service_area_geo_place(uuid,uuid) to authenticated;

-- Normalized geographic service coverage for organizations (legacy text[] remains intact).
create table if not exists public.organization_service_area_places(
  organization_id uuid not null references public.organizations(id) on delete cascade,
  geo_place_id uuid not null references public.geo_places(id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key(organization_id,geo_place_id)
);
create index if not exists organization_service_area_places_place_idx
  on public.organization_service_area_places(geo_place_id,organization_id);
alter table public.organization_service_area_places enable row level security;
revoke all on public.organization_service_area_places from public,anon,authenticated;

create or replace function public.set_my_organization_service_area_places(p_organization_id uuid,p_geo_place_ids uuid[])
returns integer language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := auth.uid(); v_count integer;
begin
  if v_uid is null or not exists(select 1 from public.memberships where organization_id=p_organization_id and user_id=v_uid and member_role in ('owner','admin','manager')) then
    raise exception 'صلاحية إدارة النشاط مطلوبة' using errcode='42501';
  end if;
  if coalesce(cardinality(p_geo_place_ids),0)>100 then raise exception 'عدد مناطق الخدمة أكبر من الحد المسموح'; end if;
  select count(distinct x) into v_count from unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x
  where not exists(select 1 from public.geo_places p where p.id=x and p.country_iso3='EGY' and p.is_active);
  if v_count>0 then raise exception 'تحتوي مناطق الخدمة على مكان غير معتمد' using errcode='23514'; end if;
  delete from public.organization_service_area_places where organization_id=p_organization_id;
  insert into public.organization_service_area_places(organization_id,geo_place_id)
  select p_organization_id,x from (select distinct unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x) s;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function public.set_my_organization_service_area_places(uuid,uuid[]) from public,anon;
grant execute on function public.set_my_organization_service_area_places(uuid,uuid[]) to authenticated;

create or replace function public.admin_set_organization_service_area_places(p_organization_id uuid,p_geo_place_ids uuid[])
returns integer language plpgsql security definer set search_path=''
as $$
declare v_count integer;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  if coalesce(cardinality(p_geo_place_ids),0)>100 then raise exception 'عدد مناطق الخدمة أكبر من الحد المسموح'; end if;
  select count(distinct x) into v_count from unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x
  where not exists(select 1 from public.geo_places p where p.id=x and p.country_iso3='EGY' and p.is_active);
  if v_count>0 then raise exception 'تحتوي مناطق الخدمة على مكان غير معتمد' using errcode='23514'; end if;
  delete from public.organization_service_area_places where organization_id=p_organization_id;
  insert into public.organization_service_area_places(organization_id,geo_place_id)
  select p_organization_id,x from (select distinct unnest(coalesce(p_geo_place_ids,'{}'::uuid[])) x) s;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function public.admin_set_organization_service_area_places(uuid,uuid[]) from public,anon;
grant execute on function public.admin_set_organization_service_area_places(uuid,uuid[]) to authenticated;
