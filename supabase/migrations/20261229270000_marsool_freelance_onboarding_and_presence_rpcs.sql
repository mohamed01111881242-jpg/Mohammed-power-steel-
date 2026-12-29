-- First self-service entry points for the independent Marsool freelance lane.
-- No legacy courier tables are read or written. Company couriers remain contract-gated
-- and will receive a separate onboarding flow.
create or replace function public.marsool_register_courier(
  p_vehicle_details jsonb default '{}'::jsonb,
  p_operational_details jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.marsool_courier_profiles%rowtype;
begin
  if v_user_id is null then
    raise exception 'يجب تسجيل الدخول أولاً' using errcode = '42501';
  end if;
  if p_vehicle_details is null or jsonb_typeof(p_vehicle_details) <> 'object'
     or p_operational_details is null or jsonb_typeof(p_operational_details) <> 'object' then
    raise exception 'بيانات المركبة والتشغيل يجب أن تكون كائنات JSON صالحة' using errcode = '22023';
  end if;

  select * into v_profile
  from public.marsool_courier_profiles
  where user_id = v_user_id
  for update;

  if found then
    if v_profile.courier_kind <> 'freelance' then
      raise exception 'هذا الحساب مرتبط بمسار مندوب شركة ولا يمكن تحويله إلى مندوب حر' using errcode = '23514';
    end if;
    update public.marsool_courier_profiles
    set vehicle_details = p_vehicle_details,
        operational_details = p_operational_details,
        updated_at = now()
    where user_id = v_user_id
    returning * into v_profile;
  else
    insert into public.marsool_courier_profiles(
      user_id, courier_kind, approval_status, account_status,
      vehicle_details, operational_details
    ) values (
      v_user_id, 'freelance', 'pending', 'active',
      p_vehicle_details, p_operational_details
    ) returning * into v_profile;
  end if;

  return jsonb_build_object(
    'user_id', v_profile.user_id,
    'courier_kind', v_profile.courier_kind,
    'approval_status', v_profile.approval_status,
    'account_status', v_profile.account_status,
    'vehicle_details', v_profile.vehicle_details,
    'operational_details', v_profile.operational_details,
    'created_at', v_profile.created_at,
    'updated_at', v_profile.updated_at
  );
end;
$$;

create or replace function public.marsool_get_courier_profile()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_profile public.marsool_courier_profiles%rowtype;
begin
  if auth.uid() is null then
    raise exception 'يجب تسجيل الدخول أولاً' using errcode = '42501';
  end if;

  select * into v_profile
  from public.marsool_courier_profiles
  where user_id = auth.uid();

  if not found then
    return null;
  end if;

  return jsonb_build_object(
    'user_id', v_profile.user_id,
    'courier_kind', v_profile.courier_kind,
    'approval_status', v_profile.approval_status,
    'account_status', v_profile.account_status,
    'vehicle_details', v_profile.vehicle_details,
    'operational_details', v_profile.operational_details,
    'created_at', v_profile.created_at,
    'updated_at', v_profile.updated_at
  );
end;
$$;

create or replace function public.marsool_set_presence(
  p_is_available boolean,
  p_latitude numeric default null,
  p_longitude numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.marsool_courier_profiles%rowtype;
  v_presence public.marsool_presence%rowtype;
begin
  if v_user_id is null then
    raise exception 'يجب تسجيل الدخول أولاً' using errcode = '42501';
  end if;
  if p_is_available is null then
    raise exception 'حالة الإتاحة مطلوبة' using errcode = '22023';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or (p_latitude is not null and p_latitude not between -90 and 90)
     or (p_longitude is not null and p_longitude not between -180 and 180) then
    raise exception 'إحداثيات الموقع غير صحيحة' using errcode = '22023';
  end if;
  if p_is_available and (p_latitude is null or p_longitude is null) then
    raise exception 'يجب إرسال الموقع الحالي قبل تفعيل استقبال الطلبات' using errcode = '22023';
  end if;

  select * into v_profile
  from public.marsool_courier_profiles
  where user_id = v_user_id
  for update;

  if not found
     or v_profile.courier_kind <> 'freelance'
     or v_profile.approval_status <> 'approved'
     or v_profile.account_status <> 'active' then
    raise exception 'لا يمكن تفعيل الاستقبال قبل اعتماد حساب المندوب الحر' using errcode = '42501';
  end if;

  insert into public.marsool_presence(
    courier_user_id, is_available, last_latitude, last_longitude,
    last_location_at, heartbeat_at, updated_at
  ) values (
    v_user_id, p_is_available, p_latitude, p_longitude,
    case when p_latitude is null then null else now() end,
    now(), now()
  )
  on conflict (courier_user_id) do update set
    is_available = excluded.is_available,
    last_latitude = coalesce(excluded.last_latitude, public.marsool_presence.last_latitude),
    last_longitude = coalesce(excluded.last_longitude, public.marsool_presence.last_longitude),
    last_location_at = case when excluded.last_location_at is null
      then public.marsool_presence.last_location_at else excluded.last_location_at end,
    heartbeat_at = now(),
    updated_at = now()
  returning * into v_presence;

  return jsonb_build_object(
    'is_available', v_presence.is_available,
    'heartbeat_at', v_presence.heartbeat_at,
    'location_updated', v_presence.last_location_at = v_presence.heartbeat_at
  );
end;
$$;

revoke all on function public.marsool_register_courier(jsonb,jsonb) from public, anon;
revoke all on function public.marsool_get_courier_profile() from public, anon;
revoke all on function public.marsool_set_presence(boolean,numeric,numeric) from public, anon;
grant execute on function public.marsool_register_courier(jsonb,jsonb) to authenticated;
grant execute on function public.marsool_get_courier_profile() to authenticated;
grant execute on function public.marsool_set_presence(boolean,numeric,numeric) to authenticated;

comment on function public.marsool_register_courier(jsonb,jsonb) is
  'Self-registers only an independent Marsool freelance profile; approval remains administrative.';
comment on function public.marsool_set_presence(boolean,numeric,numeric) is
  'Changes only the caller own Marsool freelance presence after approval; never touches legacy courier presence.';
