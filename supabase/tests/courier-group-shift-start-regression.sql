-- Regression: group supervisor and admin-defined shift start points survive geographic catalog linking.
begin;
do $$
declare
  v_user uuid:=gen_random_uuid();
  v_supervisor uuid:=gen_random_uuid();
  v_group uuid:=gen_random_uuid();
  v_place uuid;
  v_lat double precision:=30.12345;
  v_lng double precision:=31.54321;
  v_radius integer:=175;
  v_start time:='08:30';
begin
  insert into auth.users(id) values(v_user),(v_supervisor);
  insert into public.geo_places(country_iso3,admin_level,source_name,display_name,display_name_ar,normalized_name,source_provider,source_collection,source_id,source_license,source_snapshot,is_active)
  values('EGY','ADM2','Shift fixture','Shift fixture','منطقة بدء الوردية','منطقة بدء الوردية','fixture','fixture','shift-start-place','test','fixture',true)
  returning id into v_place;

  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by)
  values(v_group,'مجموعة اختبار الوردية','platform',null,v_user);
  insert into public.courier_zone_group_members(group_id,user_id) values(v_group,v_supervisor);
  perform set_config('request.jwt.claim.sub',v_user::text,true);
  if not public.admin_set_courier_zone_group_supervisor(v_group,v_supervisor) then
    raise exception 'Group supervisor assignment did not confirm';
  end if;
  if (select supervisor_user_id from public.courier_zone_groups where id=v_group) is distinct from v_supervisor then
    raise exception 'Assigned group supervisor was not preserved';
  end if;
  begin
    perform public.admin_set_courier_zone_group_supervisor(v_group,v_user);
    raise exception 'Non-member supervisor unexpectedly accepted';
  exception when check_violation then null;
  end;
  if (select supervisor_user_id from public.courier_zone_groups where id=v_group) is distinct from v_supervisor then
    raise exception 'Rejected non-member supervisor changed the saved supervisor';
  end if;


  insert into public.courier_start_assignments(
    user_id,courier_source,organization_id,place_label,latitude,longitude,radius_m,start_time,
    active_from,active_until,created_by,geo_city_place_id
  ) values(
    v_user,'platform',null,'نقطة بدء الوردية المعتمدة',v_lat,v_lng,v_radius,v_start,
    current_date,current_date,v_user,v_place
  );
  if not exists(
    select 1 from public.courier_start_assignments
    where user_id=v_user and geo_city_place_id=v_place
      and place_label='نقطة بدء الوردية المعتمدة'
      and latitude=v_lat and longitude=v_lng and radius_m=v_radius and start_time=v_start
  ) then raise exception 'Admin-selected shift start location or schedule changed'; end if;

  update public.courier_start_assignments set geo_city_place_id=null where user_id=v_user;
  if not exists(
    select 1 from public.courier_start_assignments
    where user_id=v_user and geo_city_place_id is null
      and place_label='نقطة بدء الوردية المعتمدة'
      and latitude=v_lat and longitude=v_lng and radius_m=v_radius and start_time=v_start
  ) then raise exception 'Clearing optional canonical place ID changed the admin-defined start point'; end if;

  begin
    update public.courier_start_assignments set geo_city_place_id=gen_random_uuid() where user_id=v_user;
    raise exception 'Unknown shift start place unexpectedly accepted';
  exception when foreign_key_violation then null;
  end;
end $$;
rollback;
