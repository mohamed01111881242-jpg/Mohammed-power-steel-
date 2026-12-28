-- Run after the geographic catalog migration and geo-place reference migration.
begin;
create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as $auth$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $auth$;
do $test$
declare
  v_active uuid;
  v_inactive uuid;
  v_org uuid;
  v_request uuid;
  v_user uuid := gen_random_uuid();
  v_courier uuid := gen_random_uuid();
  v_area_count integer;
  v_application uuid;
  v_route uuid;
  v_fare uuid;
  v_fare_upsert uuid;
begin
  insert into public.geo_places(country_iso3,admin_level,source_name,display_name,display_name_ar,normalized_name,source_provider,source_collection,source_id,source_license,source_snapshot,is_active)
  values('EGY','ADM2','Fixture city','Fixture city','مدينة الربط','مدينة الربط','fixture','fixture','geo-link-active','test','fixture',true)
  returning id into v_active;
  insert into public.geo_places(country_iso3,admin_level,source_name,display_name,display_name_ar,normalized_name,source_provider,source_collection,source_id,source_license,source_snapshot,is_active)
  values('EGY','ADM2','Inactive city','Inactive city','مدينة غير معتمدة','مدينة غير معتمدة','fixture','fixture','geo-link-inactive','test','fixture',false)
  returning id into v_inactive;

  perform set_config('request.jwt.claim.sub',v_user::text,true);
  perform public.bus_register_driver(
    'سائق اختبار','01000000000','ميكروباص','ABC123','أبيض',14,'مدينة الربط',v_active
  );
  if not exists(select 1 from public.bus_driver_profiles where user_id=v_user and geo_city_place_id=v_active and service_area='مدينة الربط') then
    raise exception 'Bus driver profile did not persist its canonical operating area';
  end if;
  perform public.bus_register_driver(
    'سائق اختبار','01000000000','ميكروباص','ABC123','أبيض',14,'منطقة قديمة'
  );
  if not exists(select 1 from public.bus_driver_profiles where user_id=v_user and geo_city_place_id is null and service_area='منطقة قديمة') then
    raise exception 'Legacy bus driver registration left a stale geographic place reference';
  end if;

  insert into public.geo_boundaries(place_id,geometry_geojson,geometry_sha256,quality_status,source_snapshot)
  values(v_active,'{"type":"Polygon","coordinates":[[[31,30],[32,30],[32,31],[31,31],[31,30]]]}',repeat('b',64),'valid','fixture-v1');
  select public.bus_admin_upsert_fare_rule(
    null,'مدينة الربط','خط تعريفة جغرافي','ميكروباص',25,2,true,v_active
  ) into v_fare_upsert;
  if not exists(
    select 1 from public.bus_fare_rules
    where id=v_fare_upsert and geo_city_place_id=v_active
      and service_area='مدينة الربط' and fare_per_seat=25 and booking_fee=2
  ) then
    raise exception 'Atomic bus fare upsert did not persist canonical city and fare data together';
  end if;
  select public.bus_admin_upsert_fare_rule(
    v_fare_upsert,'مدينة الربط','خط تعريفة جغرافي','ميكروباص',27,2,true,v_active
  ) into v_fare;
  if v_fare<>v_fare_upsert or not exists(
    select 1 from public.bus_fare_rules where id=v_fare_upsert and fare_per_seat=27
  ) then
    raise exception 'Atomic bus fare edit did not update the existing fare rule';
  end if;
  perform public.bus_admin_upsert_fare_rule(
    v_fare_upsert,'مدينة الربط','خط تعريفة جغرافي','ميكروباص',28,2,true
  );
  if not exists(select 1 from public.bus_fare_rules where id=v_fare_upsert and geo_city_place_id is null and fare_per_seat=28) then
    raise exception 'Legacy seven-argument fare RPC did not clear the canonical reference when called without a place ID';
  end if;
  perform public.bus_admin_upsert_fare_rule(
    v_fare_upsert,'اسم منطقة قديم','خط تعريفة جغرافي','ميكروباص',28,2,true
  );
  if not exists(select 1 from public.bus_fare_rules where id=v_fare_upsert and geo_city_place_id is null and service_area='اسم منطقة قديم') then
    raise exception 'Legacy seven-argument fare RPC left a stale geographic place reference';
  end if;
  begin
    perform public.bus_admin_upsert_fare_rule(
      null,'مدينة غير معتمدة','خط غير معتمد','ميكروباص',20,0,true,v_inactive
    );
    raise exception 'Atomic bus fare upsert accepted an inactive geographic place';
  exception when check_violation then null;
  end;
  begin
    perform public.bus_admin_upsert_fare_rule(
      null,'اسم مختلف','خط غير مطابق','ميكروباص',20,0,true,v_active
    );
    raise exception 'Atomic bus fare upsert accepted a mismatched city label';
  exception when check_violation then null;
  end;
  select public.bus_admin_upsert_fare_rule(null,'مدينة الربط','خط اختبار','ميكروباص',10,0,true,v_active) into v_fare;
  if not exists(select 1 from public.bus_fare_rules where id=v_fare and geo_city_place_id=v_active and service_area='مدينة الربط') then
    raise exception 'Bus fare rule did not atomically retain the canonical place ID and display name';
  end if;
  begin
    perform public.bus_admin_upsert_fare_rule(v_fare,'مدينة الربط','خط اختبار','ميكروباص',10,0,true,v_inactive);
    raise exception 'Bus fare rule accepted an inactive city';
  exception when check_violation then null;
  end;
  insert into public.bus_routes(fare_rule_id,service_area,route_name)
  values(v_fare,'اسم قديم','خط اختبار') returning id into v_route;
  if not exists(select 1 from public.bus_routes where id=v_route and geo_city_place_id=v_active and service_area='مدينة الربط') then
    raise exception 'Bus route did not inherit the canonical city and area label from its fare rule';
  end if;
  perform public.bus_admin_upsert_fare_rule(
    v_fare,'اسم منطقة محدث','خط اختبار','ميكروباص',10,0,true
  );
  if not exists(select 1 from public.bus_routes where id=v_route and geo_city_place_id is null and service_area='اسم منطقة محدث') then
    raise exception 'Legacy fare edits did not synchronize the route label and clear the stale place reference';
  end if;
  insert into public.bus_route_stops(route_id,stop_order,stop_name,district_name,lat,lng)
  values(v_route,1,'محطة اختبار','منطقة الربط',30.5,31.5);
  if not exists(select 1 from public.bus_route_stops where route_id=v_route and geo_city_place_id=v_active) then
    raise exception 'Bus stop GPS did not resolve the canonical city';
  end if;
  begin
    update public.bus_route_stops set geo_city_place_id=v_inactive where route_id=v_route;
    raise exception 'Bus stop accepted an inactive city reference';
  exception when check_violation then null;
  end;

  insert into public.platform_courier_presence(user_id,current_latitude,current_longitude)
  values(v_user,30.5,31.5);
  if not exists(select 1 from public.platform_courier_presence where user_id=v_user and geo_city_place_id=v_active and current_city='مدينة الربط') then
    raise exception 'Platform courier GPS did not resolve the canonical city';
  end if;
  update public.platform_courier_presence set current_longitude=34 where user_id=v_user;
  if exists(select 1 from public.platform_courier_presence where user_id=v_user and (geo_city_place_id is not null or current_city is not null)) then
    raise exception 'Platform courier retained a stale city after leaving validated boundary';
  end if;
  update public.platform_courier_presence set current_latitude=120,current_longitude=31.5 where user_id=v_user;
  if exists(select 1 from public.platform_courier_presence where user_id=v_user and (geo_city_place_id is not null or current_city is not null)) then
    raise exception 'Platform courier retained a stale city after invalid GPS coordinates';
  end if;
  update public.platform_courier_presence set current_latitude=30.5,current_longitude=31.5 where user_id=v_user;
  if not exists(select 1 from public.platform_courier_presence where user_id=v_user and geo_city_place_id=v_active and current_city='مدينة الربط') then
    raise exception 'Platform courier city did not recover after valid GPS coordinates';
  end if;
  update public.platform_courier_presence set current_longitude=null where user_id=v_user;
  if exists(select 1 from public.platform_courier_presence where user_id=v_user and (geo_city_place_id is not null or current_city is not null)) then
    raise exception 'Platform courier retained a stale city after GPS coordinates were cleared';
  end if;

  insert into public.organizations(name,account_type,city,created_by)
  values('Legacy organization','company','العبور',v_user) returning id into v_org;
  if (select city from public.organizations where id=v_org)<>'العبور' then
    raise exception 'Legacy city text changed during additive migration';
  end if;
  update public.organizations set geo_city_place_id=v_active where id=v_org;
  if (select geo_city_place_id from public.organizations where id=v_org) is distinct from v_active then
    raise exception 'Active Egypt place reference was not persisted';
  end if;

  insert into public.service_requests(organization_id,created_by,request_type,title,details,city)
  values(v_org,v_user,'other','Legacy request','Fixture details','القاهرة') returning id into v_request;
  perform set_config('request.jwt.claim.sub',v_user::text,true);
  if not public.set_my_service_request_geo_place(v_request,v_active) then raise exception 'Secure request place RPC did not confirm success'; end if;
  perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
  begin
    perform public.set_my_service_request_geo_place(v_request,v_active);
    raise exception 'Another user unexpectedly linked a request place';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',v_user::text,true);
  if (select city from public.service_requests where id=v_request)<>'القاهرة' then
    raise exception 'Service request legacy city text was not preserved';
  end if;

  begin
    update public.organizations set geo_city_place_id=v_inactive where id=v_org;
    raise exception 'Inactive place reference unexpectedly accepted';
  exception when check_violation then null;
  end;

  begin
    update public.organizations set geo_city_place_id=gen_random_uuid() where id=v_org;
    raise exception 'Unknown place reference unexpectedly accepted';
  exception when check_violation or foreign_key_violation then null;
  end;

  insert into public.platform_courier_profiles(user_id) values(v_user);
  perform set_config('request.jwt.claim.sub',v_user::text,true);
  select public.set_my_platform_courier_service_area_places(array[v_active]) into v_area_count;
  if v_area_count<>1 or not exists(select 1 from public.platform_courier_service_area_places where user_id=v_user and geo_place_id=v_active) then
    raise exception 'Platform courier geographic coverage did not persist';
  end if;

  insert into public.delivery_company_applications(organization_id,courier_user_id,status) values(v_org,v_user,'pending') returning id into v_application;
  select public.set_my_delivery_company_application_service_area_places(v_application,array[v_active]) into v_area_count;
  if v_area_count<>1 or not exists(select 1 from public.delivery_company_application_service_area_places where application_id=v_application and geo_place_id=v_active) then
    raise exception 'Company application geographic coverage did not persist';
  end if;

  insert into public.memberships(organization_id,user_id,member_role) values(v_org,v_user,'owner'),(v_org,v_courier,'staff');
  insert into public.delivery_courier_presence(organization_id,user_id,current_latitude,current_longitude)
  values(v_org,v_courier,30.5,31.5);
  if not exists(select 1 from public.delivery_courier_presence where organization_id=v_org and user_id=v_courier and geo_city_place_id=v_active and current_city='مدينة الربط') then
    raise exception 'Company courier GPS did not resolve the canonical city';
  end if;
  update public.service_requests set request_type='delivery' where id=v_request;
  insert into public.delivery_handoff_details(request_id,dropoff_latitude,dropoff_longitude) values(v_request,30.5,31.5);
  if (select dropoff_geo_place_id from public.delivery_handoff_details where request_id=v_request) is distinct from v_active then
    raise exception 'Delivery GPS did not resolve the canonical destination city';
  end if;
  if not public.set_my_delivery_dropoff_geo_place(v_request,v_active) then
    raise exception 'Delivery destination place reference did not persist';
  end if;
  if (select dropoff_geo_place_id from public.delivery_handoff_details where request_id=v_request) is distinct from v_active then
    raise exception 'Delivery handoff destination place ID mismatch';
  end if;

  select public.set_my_organization_service_area_places(v_org,array[v_active]) into v_area_count;
  if v_area_count<>1 or not exists(select 1 from public.organization_service_area_places where organization_id=v_org and geo_place_id=v_active) then
    raise exception 'Organization geographic service coverage did not persist';
  end if;


  insert into public.delivery_courier_profiles(organization_id,courier_user_id) values(v_org,v_courier);
  select public.set_company_courier_service_area_places(v_org,v_courier,array[v_active]) into v_area_count;
  if v_area_count<>1 or not exists(select 1 from public.company_courier_service_area_places where organization_id=v_org and courier_user_id=v_courier and geo_place_id=v_active) then
    raise exception 'Company courier geographic coverage did not persist';
  end if;

  if not exists(select 1 from pg_class where oid='public.platform_courier_service_area_places'::regclass and relrowsecurity) then
    raise exception 'Platform courier place mapping table must have RLS enabled';
  end if;
  if not exists(select 1 from pg_class where oid='public.company_courier_service_area_places'::regclass and relrowsecurity) then
    raise exception 'Company courier place mapping table must have RLS enabled';
  end if;
end;
$test$;
rollback;
