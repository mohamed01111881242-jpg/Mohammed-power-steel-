-- Make each courier group's shift start an explicit admin-owned setting.
-- Weekly assignment must never infer the start point from an operating polygon centroid.
alter table public.courier_zone_groups
  add column if not exists shift_start_place_label text,
  add column if not exists shift_start_latitude double precision,
  add column if not exists shift_start_longitude double precision,
  add column if not exists shift_start_radius_m integer not null default 100,
  add column if not exists shift_start_time time not null default '09:00',
  add column if not exists shift_start_geo_place_id uuid references public.geo_places(id) on delete restrict;

alter table public.courier_zone_groups
  drop constraint if exists courier_zone_groups_shift_start_coordinates_check;
alter table public.courier_zone_groups
  add constraint courier_zone_groups_shift_start_coordinates_check check (
    (shift_start_latitude is null and shift_start_longitude is null)
    or (shift_start_latitude between -90 and 90 and shift_start_longitude between -180 and 180)
  );
alter table public.courier_zone_groups
  drop constraint if exists courier_zone_groups_shift_start_radius_check;
alter table public.courier_zone_groups
  add constraint courier_zone_groups_shift_start_radius_check
  check (shift_start_radius_m between 25 and 500);

comment on column public.courier_zone_groups.shift_start_latitude is
  'Exact shift-start latitude explicitly selected by platform administration; never calculated from an operating polygon.';
comment on column public.courier_zone_groups.shift_start_geo_place_id is
  'Optional canonical Egypt city/administrative place corresponding to the admin-selected shift start.';

create or replace function public.admin_set_courier_zone_group_shift_start(
  p_group_id uuid,
  p_place_label text,
  p_latitude double precision,
  p_longitude double precision,
  p_radius_m integer default 100,
  p_start_time time default '09:00',
  p_geo_place_id uuid default null
)
returns boolean
language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  if p_group_id is null or length(trim(coalesce(p_place_label,''))) not between 2 and 180
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null or p_longitude not between -180 and 180
     or p_radius_m not between 25 and 500 or p_start_time is null then
    raise exception 'بيانات نقطة بداية الوردية غير صحيحة' using errcode='22023';
  end if;
  if p_geo_place_id is not null and not exists (
    select 1 from public.geo_places where id=p_geo_place_id and country_iso3='EGY' and is_active
  ) then
    raise exception 'المدينة المختارة غير معتمدة أو غير نشطة' using errcode='23514';
  end if;
  update public.courier_zone_groups
  set shift_start_place_label=trim(p_place_label),
      shift_start_latitude=p_latitude,
      shift_start_longitude=p_longitude,
      shift_start_radius_m=p_radius_m,
      shift_start_time=p_start_time,
      shift_start_geo_place_id=p_geo_place_id,
      updated_at=now()
  where id=p_group_id and is_active;
  if not found then raise exception 'مجموعة المندوبين غير موجودة أو متوقفة'; end if;
  return true;
end;
$$;
revoke all on function public.admin_set_courier_zone_group_shift_start(uuid,text,double precision,double precision,integer,time,uuid) from public,anon;
grant execute on function public.admin_set_courier_zone_group_shift_start(uuid,text,double precision,double precision,integer,time,uuid) to authenticated;

create or replace function public.admin_get_courier_zone_group_shift_settings(p_group_id uuid)
returns table(
  group_id uuid, group_name text, supervisor_user_id uuid,
  shift_start_place_label text, shift_start_latitude double precision,
  shift_start_longitude double precision, shift_start_radius_m integer,
  shift_start_time time, shift_start_geo_place_id uuid
)
language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  return query
  select g.id,g.name,g.supervisor_user_id,g.shift_start_place_label,
         g.shift_start_latitude,g.shift_start_longitude,g.shift_start_radius_m,
         g.shift_start_time,g.shift_start_geo_place_id
  from public.courier_zone_groups g where g.id=p_group_id;
end;
$$;
revoke all on function public.admin_get_courier_zone_group_shift_settings(uuid) from public,anon;
grant execute on function public.admin_get_courier_zone_group_shift_settings(uuid) to authenticated;

-- Weekly assignment uses the exact admin-selected group point; no polygon centroid fallback.
create or replace function public.admin_assign_courier_zone_group_weekly(p_group_id uuid,p_start_time time)
returns integer language plpgsql security definer set search_path=''
as $$
declare
  v_group public.courier_zone_groups%rowtype;
  v_count integer:=0;
  v_member record;
  v_assignment_id uuid;
  v_effective_time time;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  select * into v_group from public.courier_zone_groups where id=p_group_id and is_active for update;
  if v_group.id is null then raise exception 'مجموعة المندوبين غير موجودة أو متوقفة'; end if;
  if v_group.shift_start_latitude is null or v_group.shift_start_longitude is null
     or nullif(trim(coalesce(v_group.shift_start_place_label,'')),'') is null then
    raise exception 'حدد نقطة بداية الوردية للمجموعة من الإدارة أولاً؛ لن يتم استخدام مركز النطاق تلقائياً';
  end if;
  v_effective_time:=coalesce(p_start_time,v_group.shift_start_time);
  for v_member in
    select user_id from public.courier_zone_group_members where group_id=p_group_id order by created_at
  loop
    v_assignment_id:=public.admin_assign_courier_start_location(
      v_member.user_id,v_group.courier_source,v_group.organization_id,
      v_group.shift_start_place_label,v_group.shift_start_latitude,
      v_group.shift_start_longitude,v_group.shift_start_radius_m,v_effective_time
    );
    update public.courier_start_assignments
      set geo_city_place_id=v_group.shift_start_geo_place_id,updated_at=now()
      where id=v_assignment_id;
    v_count:=v_count+1;
  end loop;
  if v_count=0 then raise exception 'المجموعة لا تحتوي على مناديب'; end if;
  return v_count;
end;
$$;
revoke all on function public.admin_assign_courier_zone_group_weekly(uuid,time) from public,anon;
grant execute on function public.admin_assign_courier_zone_group_weekly(uuid,time) to authenticated;
notify pgrst,'reload schema';
