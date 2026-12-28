-- Regression for explicit group shift start point and supervisor retention.
begin;
do $$
declare
  v_admin uuid:=gen_random_uuid();
  v_supervisor uuid:=gen_random_uuid();
  v_group uuid:=gen_random_uuid();
  v_place uuid;
  v_lat double precision:=30.0444;
  v_lng double precision:=31.2357;
  v_radius integer:=225;
  v_time time:='07:45';
begin
  insert into auth.users(id) values(v_admin),(v_supervisor);
  insert into public.geo_places(country_iso3,admin_level,source_name,display_name,display_name_ar,normalized_name,source_provider,source_collection,source_id,source_license,source_snapshot,is_active)
  values('EGY','ADM2','Group shift fixture','Group shift fixture','نقطة تجمع المجموعة','نقطة تجمع المجموعة','fixture','fixture','group-shift-place','test','fixture',true)
  returning id into v_place;
  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by)
  values(v_group,'مجموعة وردية اختبار','platform',null,v_admin);
  insert into public.courier_zone_group_members(group_id,user_id) values(v_group,v_supervisor);
  perform set_config('request.jwt.claim.sub',v_admin::text,true);
  perform public.admin_set_courier_zone_group_supervisor(v_group,v_supervisor);
  perform public.admin_set_courier_zone_group_shift_start(
    v_group,'نقطة التجمع المعتمدة',v_lat,v_lng,v_radius,v_time,v_place
  );
  if not exists(
    select 1 from public.courier_zone_groups
    where id=v_group and supervisor_user_id=v_supervisor
      and shift_start_place_label='نقطة التجمع المعتمدة'
      and shift_start_latitude=v_lat and shift_start_longitude=v_lng
      and shift_start_radius_m=v_radius and shift_start_time=v_time
      and shift_start_geo_place_id=v_place
  ) then raise exception 'Group supervisor or admin-defined shift start settings were not retained'; end if;
  if (select count(*) from public.admin_get_courier_zone_group_shift_settings(v_group))<>1 then
    raise exception 'Admin group shift settings readback failed';
  end if;
  begin
    perform public.admin_set_courier_zone_group_shift_start(
      v_group,'',v_lat,v_lng,v_radius,v_time,v_place
    );
    raise exception 'Invalid group start point unexpectedly accepted';
  exception when sqlstate '22023' then null;
  end;
  if not exists(
    select 1 from public.courier_zone_groups
    where id=v_group and shift_start_latitude=v_lat and shift_start_longitude=v_lng
      and shift_start_place_label='نقطة التجمع المعتمدة'
  ) then raise exception 'Rejected update modified the existing approved group start point'; end if;
end $$;
rollback;
