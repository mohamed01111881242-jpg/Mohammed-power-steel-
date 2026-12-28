-- Run only after 20261228120000_create_automatic_geographic_catalog.sql
-- This file is intended for a disposable PostgreSQL/Supabase replay.
begin;

do $$
declare
  v_place_id uuid;
  v_inactive_place_id uuid;
  v_found uuid;
  v_search_count integer;
  v_polygon jsonb := '{"type":"Polygon","coordinates":[[[31,30],[32,30],[32,31],[31,31],[31,30]]]}';
  v_polygon_with_hole jsonb := '{"type":"Polygon","coordinates":[[[31,30],[32,30],[32,31],[31,31],[31,30]],[[31.4,30.4],[31.6,30.4],[31.6,30.6],[31.4,30.6],[31.4,30.4]]]}';
  v_multi jsonb := '{"type":"MultiPolygon","coordinates":[[[[31,30],[31.2,30],[31.2,30.2],[31,30.2],[31,30]]],[[[32,30],[32.2,30],[32.2,30.2],[32,30.2],[32,30]]]]}';
begin
  if private.normalize_geo_name('  أإآٱىـ  القاهرة  ') <> 'ااااي القاهرة' then
    raise exception 'Arabic search normalization regression';
  end if;
  if not private.geo_geometry_contains_point(30.5,31.5,v_polygon) then
    raise exception 'Polygon interior point should resolve';
  end if;
  if private.geo_geometry_contains_point(31.5,33.0,v_polygon) then
    raise exception 'Point outside polygon must not resolve';
  end if;
  if private.geo_geometry_contains_point(30.5,31.5,v_polygon_with_hole) then
    raise exception 'Point inside polygon hole must not resolve';
  end if;
  if not private.geo_geometry_contains_point(30.1,32.1,v_multi) then
    raise exception 'Point in second multipolygon part should resolve';
  end if;
  if private.geo_geometry_contains_point(95,31.5,v_polygon) then
    raise exception 'Out-of-range latitude must fail closed';
  end if;
  insert into public.geo_places(
    country_iso3,admin_level,source_name,display_name,normalized_name,
    source_provider,source_collection,source_id,source_license,source_snapshot,is_active,location_geojson
  ) values (
    'EGY','ADM2','Test city','مدينة اختبار','مدينة اختبار',
    'fixture','fixture','test-city-001','test-only','fixture-v1',true,'{"type":"Point","coordinates":[31.5,30.5]}'::jsonb
  ) returning id into v_place_id;

  insert into public.geo_places(
    country_iso3,admin_level,source_name,display_name,normalized_name,
    source_provider,source_collection,source_id,source_license,source_snapshot,is_active
  ) values (
    'EGY','ADM2','Inactive test city','مدينة غير نشطة','مدينة غير نشطة',
    'fixture','fixture','test-city-inactive','test-only','fixture-v1',false
  ) returning id into v_inactive_place_id;

  insert into public.geo_boundaries(place_id,geometry_geojson,geometry_sha256,quality_status,source_snapshot)
  values(v_place_id,v_polygon,repeat('a',64),'valid','fixture-v1');

  select place_id into v_found
  from public.geo_resolve_place_by_point('EGY',30.5,31.5);
  if v_found is distinct from v_place_id then
    raise exception 'Point resolver did not return the containing active place';
  end if;

  select count(*) into v_search_count
  from public.geo_search_places('EGY','مدينة اختبار',20)
  where place_id=v_place_id;
  if v_search_count <> 1 then
    raise exception 'Arabic place search did not find the active canonical place';
  end if;

  select count(*) into v_search_count
  from public.geo_search_places('EGY','مدينة',20)
  where place_id=v_place_id;
  if v_search_count <> 1 then
    raise exception 'Arabic prefix autocomplete did not find the canonical place';
  end if;

  select count(*) into v_search_count
  from public.geo_list_active_admin_places('EGY',null,'ADM2',500)
  where place_id=v_place_id;
  if v_search_count <> 1 then
    raise exception 'Active administrative place listing did not return the approved district';
  end if;

  select count(*) into v_search_count
  from public.geo_list_active_admin_places('EGY',null,'ADM1',500)
  where place_id=v_place_id;
  if v_search_count <> 0 then
    raise exception 'Administrative place level filter returned the wrong level';
  end if;

  select count(*) into v_search_count
  from public.geo_list_active_admin_places('EGY',null,null,500)
  where place_id=v_inactive_place_id;
  if v_search_count <> 0 then
    raise exception 'Inactive place leaked into the public administrative place list';
  end if;

  select place_id into v_found
  from public.geo_resolve_place_by_point('EGY',30.5,33.0);
  if v_found is not null then
    raise exception 'Point resolver returned a place outside its boundary';
  end if;
end;
$$;

rollback;
