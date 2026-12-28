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
begin
  insert into public.geo_places(country_iso3,admin_level,source_name,display_name,normalized_name,source_provider,source_collection,source_id,source_license,source_snapshot,is_active)
  values('EGY','ADM2','Fixture city','مدينة الربط','مدينة الربط','fixture','fixture','geo-link-active','test','fixture',true)
  returning id into v_active;
  insert into public.geo_places(country_iso3,admin_level,source_name,display_name,normalized_name,source_provider,source_collection,source_id,source_license,source_snapshot,is_active)
  values('EGY','ADM2','Inactive city','مدينة غير معتمدة','مدينة غير معتمدة','fixture','fixture','geo-link-inactive','test','fixture',false)
  returning id into v_inactive;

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

  if not exists(select 1 from pg_class where oid='public.platform_courier_service_area_places'::regclass and relrowsecurity) then
    raise exception 'Platform courier place mapping table must have RLS enabled';
  end if;
  if not exists(select 1 from pg_class where oid='public.company_courier_service_area_places'::regclass and relrowsecurity) then
    raise exception 'Company courier place mapping table must have RLS enabled';
  end if;
end;
$$;
rollback;
