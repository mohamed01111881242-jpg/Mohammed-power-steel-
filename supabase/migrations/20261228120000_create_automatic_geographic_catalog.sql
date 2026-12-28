-- Canonical public geographic catalog. This migration is staged for disposable replay only.
-- Boundary geometries are stored as portable GeoJSON; no PostGIS extension is required.

create table if not exists public.geo_places (
  id uuid primary key default gen_random_uuid(),
  parent_id uuid references public.geo_places(id) on delete restrict,
  country_iso3 text not null check (country_iso3 ~ '^[A-Z]{3}$'),
  admin_level text not null check (admin_level in ('ADM0','ADM1','ADM2','ADM3','ADM4','ADM5','OSM')),
  source_name text not null check (char_length(trim(source_name)) between 1 and 200),
  display_name_ar text,
  display_name text not null check (char_length(trim(display_name)) between 1 and 200),
  normalized_name text not null,
  location_geojson jsonb check (location_geojson is null or (jsonb_typeof(location_geojson)='object' and location_geojson->>'type'='Point' and jsonb_typeof(location_geojson->'coordinates')='array')),
  source_provider text not null,
  source_collection text not null,
  source_id text not null,
  source_year text,
  source_snapshot text,
  source_license text not null,
  source_url text,
  is_active boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(source_provider, source_collection, country_iso3, admin_level, source_id)
);

create index if not exists geo_places_parent_idx on public.geo_places(parent_id);
create index if not exists geo_places_lookup_idx on public.geo_places(country_iso3, admin_level, normalized_name);
-- Prefix-search indexes avoid an unindexed leading-wildcard scan on the national catalog.
create index if not exists geo_places_active_prefix_idx
  on public.geo_places(country_iso3, normalized_name text_pattern_ops)
  where is_active;

create index if not exists geo_places_source_idx on public.geo_places(source_provider, source_collection, source_snapshot);

create table if not exists public.geo_boundaries (
  id uuid primary key default gen_random_uuid(),
  place_id uuid not null references public.geo_places(id) on delete cascade,
  geometry_geojson jsonb not null check (
    jsonb_typeof(geometry_geojson) = 'object'
    and geometry_geojson->>'type' in ('Polygon','MultiPolygon')
    and jsonb_typeof(geometry_geojson->'coordinates') = 'array'
  ),
  geometry_sha256 text not null check (geometry_sha256 ~ '^[a-f0-9]{64}$'),
  quality_status text not null default 'unreviewed'
    check (quality_status in ('unreviewed','valid','incomplete','rejected')),
  source_snapshot text not null,
  imported_at timestamptz not null default now(),
  unique(place_id, source_snapshot)
);

create index if not exists geo_boundaries_place_idx on public.geo_boundaries(place_id);
create index if not exists geo_boundaries_quality_idx on public.geo_boundaries(quality_status, source_snapshot);

create table if not exists public.geo_place_aliases (
  id uuid primary key default gen_random_uuid(),
  place_id uuid not null references public.geo_places(id) on delete cascade,
  alias text not null check (char_length(trim(alias)) between 1 and 200),
  normalized_alias text not null,
  language_code text,
  source_provider text not null,
  source_id text,
  created_at timestamptz not null default now(),
  unique(place_id, normalized_alias, source_provider)
);

create index if not exists geo_place_aliases_lookup_idx on public.geo_place_aliases(normalized_alias text_pattern_ops);

create table if not exists public.geo_import_runs (
  id uuid primary key default gen_random_uuid(),
  country_iso3 text not null check (country_iso3 ~ '^[A-Z]{3}$'),
  source_provider text not null,
  source_collection text not null,
  source_snapshot text not null,
  status text not null check (status in ('staged','validated','promoted','failed','superseded')),
  feature_counts jsonb not null default '{}'::jsonb,
  rejected_features jsonb not null default '[]'::jsonb,
  manifest jsonb not null default '{}'::jsonb,
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  error_summary text
);

create index if not exists geo_import_runs_country_status_idx
  on public.geo_import_runs(country_iso3, status, started_at desc);

create or replace function private.normalize_geo_name(p_value text)
returns text
language sql immutable parallel safe set search_path=''
as $$
  select lower(regexp_replace(
    btrim(translate(coalesce(p_value,''), 'أإآٱىـ', 'ااااي')),
    '[[:space:]]+', ' ', 'g'
  ));
$$;

create or replace function private.geo_geometry_contains_point(
  p_lat double precision,
  p_lng double precision,
  p_geometry jsonb
)
returns boolean
language plpgsql immutable parallel safe set search_path=''
as $$
declare
  v_type text;
  v_coordinates jsonb;
  v_polygon jsonb;
  v_ring jsonb;
  v_index integer;
  v_inside boolean;
begin
  if p_lat is null or p_lng is null
     or p_lat not between -90 and 90
     or p_lng not between -180 and 180
     or jsonb_typeof(p_geometry) <> 'object' then
    return false;
  end if;

  v_type := p_geometry->>'type';
  v_coordinates := p_geometry->'coordinates';

  if v_type = 'Polygon' then
    if jsonb_typeof(v_coordinates) <> 'array'
       or jsonb_array_length(v_coordinates) < 1 then return false; end if;
    v_ring := v_coordinates->0;
    if not private.point_in_courier_polygon(p_lat,p_lng,v_ring) then return false; end if;
    for v_index in 1..jsonb_array_length(v_coordinates)-1 loop
      if private.point_in_courier_polygon(p_lat,p_lng,v_coordinates->v_index) then
        return false;
      end if;
    end loop;
    return true;
  elsif v_type = 'MultiPolygon' then
    if jsonb_typeof(v_coordinates) <> 'array' then return false; end if;
    for v_polygon in select value from jsonb_array_elements(v_coordinates) loop
      if jsonb_typeof(v_polygon) <> 'array' or jsonb_array_length(v_polygon) < 1 then continue; end if;
      v_inside := private.point_in_courier_polygon(p_lat,p_lng,v_polygon->0);
      if v_inside then
        for v_index in 1..jsonb_array_length(v_polygon)-1 loop
          if private.point_in_courier_polygon(p_lat,p_lng,v_polygon->v_index) then
            v_inside := false;
            exit;
          end if;
        end loop;
      end if;
      if v_inside then return true; end if;
    end loop;
    return false;
  end if;
  return false;
exception when others then
  return false;
end;
$$;

create or replace function public.geo_search_places(
  p_country_iso3 text,
  p_query text,
  p_limit integer default 20
)
returns table(
  place_id uuid,
  display_name text,
  display_name_ar text,
  admin_level text,
  parent_id uuid,
  location_geojson jsonb
)
language sql stable security definer set search_path=''
as $geo_search$
  with q as (select private.normalize_geo_name(p_query) as normalized)
  select p.id,p.display_name,p.display_name_ar,p.admin_level,p.parent_id,p.location_geojson
  from public.geo_places p, q
  where p.country_iso3=upper(p_country_iso3)
    and p.is_active
    and q.normalized <> ''
    and (
      p.normalized_name like q.normalized || '%'
      or exists (
        select 1 from public.geo_place_aliases a
        where a.place_id=p.id and a.normalized_alias like q.normalized || '%'
      )
    )
  order by case when p.normalized_name=q.normalized then 0 else 1 end,
    case p.admin_level when 'OSM' then 0 when 'ADM2' then 1 when 'ADM1' then 2 else 3 end,
    p.display_name
  limit greatest(1,least(coalesce(p_limit,20),50));
$geo_search$;

create or replace function public.geo_list_active_admin_places(
  p_country_iso3 text default 'EGY',
  p_parent_id uuid default null,
  p_admin_level text default null,
  p_limit integer default 500
)
returns table(
  place_id uuid,
  display_name text,
  display_name_ar text,
  admin_level text,
  parent_id uuid
)
language sql stable security definer set search_path=''
as $geo_list$
  select p.id,p.display_name,p.display_name_ar,p.admin_level,p.parent_id
  from public.geo_places p
  where p.country_iso3=upper(coalesce(p_country_iso3,'EGY'))
    and p.is_active
    and p.admin_level in ('ADM1','ADM2')
    and (p_parent_id is null or p.parent_id=p_parent_id)
    and (p_admin_level is null or p.admin_level=upper(p_admin_level))
  order by case p.admin_level when 'ADM1' then 0 else 1 end,
    p.normalized_name,p.display_name
  limit greatest(1,least(coalesce(p_limit,500),500));
$geo_list$;

create or replace function public.geo_resolve_place_by_point(
  p_country_iso3 text,
  p_lat double precision,
  p_lng double precision
)
returns table(place_id uuid, display_name text, display_name_ar text, admin_level text, source_provider text)
language sql stable security definer set search_path=''
as $$
  select p.id, p.display_name, p.display_name_ar, p.admin_level, p.source_provider
  from public.geo_places p
  join public.geo_boundaries b on b.place_id=p.id
  where p.country_iso3=upper(p_country_iso3)
    and p.is_active
    and b.quality_status='valid'
    and private.geo_geometry_contains_point(p_lat,p_lng,b.geometry_geojson)
  order by case p.admin_level
    when 'ADM5' then 1 when 'ADM4' then 2 when 'ADM3' then 3
    when 'ADM2' then 4 when 'ADM1' then 5 when 'ADM0' then 6 else 7 end,
    p.id
  limit 1;
$$;

alter table public.geo_places enable row level security;
alter table public.geo_boundaries enable row level security;
alter table public.geo_place_aliases enable row level security;
alter table public.geo_import_runs enable row level security;

drop policy if exists geo_places_public_read on public.geo_places;
create policy geo_places_public_read on public.geo_places
  for select to anon, authenticated using (is_active);

drop policy if exists geo_boundaries_public_read on public.geo_boundaries;
create policy geo_boundaries_public_read on public.geo_boundaries
  for select to anon, authenticated using (
    quality_status='valid' and exists (
      select 1 from public.geo_places p where p.id=geo_boundaries.place_id and p.is_active
    )
  );

drop policy if exists geo_place_aliases_public_read on public.geo_place_aliases;
create policy geo_place_aliases_public_read on public.geo_place_aliases
  for select to anon, authenticated using (
    exists (select 1 from public.geo_places p where p.id=geo_place_aliases.place_id and p.is_active)
  );

revoke all on public.geo_import_runs from anon, authenticated;
revoke insert, update, delete on public.geo_places, public.geo_boundaries, public.geo_place_aliases from anon, authenticated;
grant select on public.geo_places, public.geo_boundaries, public.geo_place_aliases to anon, authenticated;
revoke all on function public.geo_search_places(text,text,integer) from public;
grant execute on function public.geo_search_places(text,text,integer) to anon, authenticated;
revoke all on function public.geo_list_active_admin_places(text,uuid,text,integer) from public;\ngrant execute on function public.geo_list_active_admin_places(text,uuid,text,integer) to anon, authenticated;\nrevoke all on function public.geo_resolve_place_by_point(text,double precision,double precision) from public;
grant execute on function public.geo_resolve_place_by_point(text,double precision,double precision) to anon, authenticated;

comment on table public.geo_places is 'Canonical, source-attributed administrative places. Catalog promotion is staged and explicit.';
comment on table public.geo_boundaries is 'Portable GeoJSON boundaries; no PostGIS dependency. Only validated active versions are exposed.';
comment on table public.geo_import_runs is 'Audit trail for automatic boundary imports; writes are service-role only.';
