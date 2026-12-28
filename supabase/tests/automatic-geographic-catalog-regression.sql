-- Run only after 20261228120000_create_automatic_geographic_catalog.sql
-- This file is intended for a disposable PostgreSQL/Supabase replay.
begin;

do $$
declare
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
end;
$$;

rollback;
