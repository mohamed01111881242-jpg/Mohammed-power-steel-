
create table if not exists public.courier_monitoring_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  courier_source text not null check (courier_source in ('company','platform')),
  organization_id uuid null references public.organizations(id) on delete set null,
  group_id uuid null references public.courier_zone_groups(id) on delete set null,
  event_type text not null check (event_type in ('zone_exit','location_stale')),
  severity text not null check (severity in ('warning','critical')),
  started_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  resolved_at timestamptz null,
  last_latitude double precision null,
  last_longitude double precision null,
  details text not null default '',
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists courier_monitoring_events_open_idx
  on public.courier_monitoring_events (user_id, courier_source, event_type, started_at desc)
  where resolved_at is null;
create unique index if not exists courier_monitoring_events_one_open_idx
  on public.courier_monitoring_events
  (user_id, courier_source, coalesce(organization_id,'00000000-0000-0000-0000-000000000000'::uuid),
   coalesce(group_id,'00000000-0000-0000-0000-000000000000'::uuid), event_type)
  where resolved_at is null;
alter table public.courier_monitoring_events enable row level security;
revoke all on public.courier_monitoring_events from anon, authenticated;

create or replace function private.courier_point_in_polygon(p_lat double precision, p_lng double precision, p_coords jsonb)
returns boolean
language plpgsql immutable
set search_path = ''
as $$
declare
  v_i jsonb; v_first_lng double precision; v_first_lat double precision;
  v_prev_lng double precision; v_prev_lat double precision;
  v_lng double precision; v_lat double precision;
  v_inside boolean := false; v_count integer := 0;
begin
  if p_coords is null or jsonb_typeof(p_coords) <> 'array' or jsonb_array_length(p_coords) < 3 then
    return false;
  end if;
  for v_i in select value from jsonb_array_elements(p_coords)
  loop
    if jsonb_typeof(v_i) <> 'array' or jsonb_array_length(v_i) < 2 then continue; end if;
    begin
      v_lng := (v_i->>0)::double precision;
      v_lat := (v_i->>1)::double precision;
    exception when others then continue;
    end;
    if v_count = 0 then
      v_first_lng := v_lng; v_first_lat := v_lat;
      v_prev_lng := v_lng; v_prev_lat := v_lat;
      v_count := 1;
      continue;
    end if;
    if ((v_lat > p_lat) <> (v_prev_lat > p_lat))
       and (p_lng < (v_prev_lng-v_lng) * (p_lat-v_lat) / nullif(v_prev_lat-v_lat,0) + v_lng) then
      v_inside := not v_inside;
    end if;
    v_prev_lng := v_lng; v_prev_lat := v_lat; v_count := v_count + 1;
  end loop;
  if v_count < 3 then return false; end if;
  if ((v_first_lat > p_lat) <> (v_prev_lat > p_lat))
     and (p_lng < (v_prev_lng-v_first_lng) * (p_lat-v_first_lat) / nullif(v_prev_lat-v_first_lat,0) + v_first_lng) then
    v_inside := not v_inside;
  end if;
  return v_inside;
end;
$$;

create or replace function private.capture_courier_geo_monitoring()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := new.user_id;
  v_org uuid;
  v_source text;
  v_lat double precision := new.current_latitude;
  v_lng double precision := new.current_longitude;
  v_available boolean := new.is_available;
  v_group record;
  v_has_zones boolean;
  v_inside boolean;
  v_now timestamptz := coalesce(new.last_seen_at, now());
  v_event uuid;
begin
  if tg_table_name = 'delivery_courier_presence' then
    v_source := 'company';
    v_org := new.organization_id;
  else
    v_source := 'platform';
    v_org := null;
  end if;

  if not v_available then
    update public.courier_monitoring_events
       set resolved_at = coalesce(resolved_at, now()),
           details = case when event_type='zone_exit' then 'تم إيقاف التوفر؛ أُغلق التنبيه.' else 'تم إيقاف التوفر؛ أُغلق تنبيه انقطاع الموقع.' end
     where user_id=v_user and courier_source=v_source
       and organization_id is not distinct from v_org
       and resolved_at is null;
    return new;
  end if;

  if v_now >= now() - interval '60 seconds' then
    update public.courier_monitoring_events
       set resolved_at=now(), details='عاد اتصال الموقع وتم استلام تحديث جديد.'
     where user_id=v_user and courier_source=v_source
       and organization_id is not distinct from v_org
       and event_type='location_stale' and resolved_at is null;
  end if;

  if v_lat is null or v_lng is null then return new; end if;

  for v_group in
    select g.id
      from public.courier_zone_groups g
      join public.courier_zone_group_members m on m.group_id=g.id
     where m.user_id=v_user and g.is_active
       and ((v_source='company' and g.courier_source='company' and g.organization_id=v_org)
         or (v_source='platform' and g.courier_source in ('platform','free') and g.organization_id is null))
  loop
    select exists(select 1 from public.courier_operating_zones z where z.group_id=v_group.id and z.is_active)
      into v_has_zones;
    if not v_has_zones then continue; end if;

    select exists(
      select 1 from public.courier_operating_zones z
       where z.group_id=v_group.id and z.is_active
         and private.courier_point_in_polygon(v_lat,v_lng,z.polygon_coordinates)
    ) into v_inside;

    if v_inside then
      update public.courier_monitoring_events
         set resolved_at=now(), last_seen_at=v_now,
             last_latitude=v_lat,last_longitude=v_lng,
             details='عاد المندوب إلى نطاق التشغيل المحدد.'
       where user_id=v_user and courier_source=v_source
         and organization_id is not distinct from v_org
         and group_id=v_group.id and event_type='zone_exit' and resolved_at is null;
    else
      insert into public.courier_monitoring_events
        (user_id,courier_source,organization_id,group_id,event_type,severity,last_seen_at,last_latitude,last_longitude,details,metadata)
      values
        (v_user,v_source,v_org,v_group.id,'zone_exit','critical',v_now,v_lat,v_lng,
         'المندوب خارج جميع نطاقات التشغيل النشطة المرتبطة بمجموعته.',
         jsonb_build_object('checked_at',now()))
      on conflict do nothing;

      update public.courier_monitoring_events
         set last_seen_at=v_now,last_latitude=v_lat,last_longitude=v_lng,
             severity='critical',
             details='المندوب ما زال خارج جميع نطاقات التشغيل النشطة المرتبطة بمجموعته.'
       where user_id=v_user and courier_source=v_source
         and organization_id is not distinct from v_org
         and group_id=v_group.id and event_type='zone_exit' and resolved_at is null;
    end if;
  end loop;
  return new;
end;
$$;
revoke all on function private.courier_point_in_polygon(double precision,double precision,jsonb) from public, anon, authenticated;
revoke all on function private.capture_courier_geo_monitoring() from public, anon, authenticated;

drop trigger if exists trg_capture_delivery_courier_geo_monitoring on public.delivery_courier_presence;
create trigger trg_capture_delivery_courier_geo_monitoring
after insert or update of is_available,current_latitude,current_longitude,last_seen_at
on public.delivery_courier_presence
for each row execute function private.capture_courier_geo_monitoring();

drop trigger if exists trg_capture_platform_courier_geo_monitoring on public.platform_courier_presence;
create trigger trg_capture_platform_courier_geo_monitoring
after insert or update of is_available,current_latitude,current_longitude,last_seen_at,location_permission
on public.platform_courier_presence
for each row execute function private.capture_courier_geo_monitoring();

create or replace function public.admin_list_courier_monitoring_events()
returns table (
  id uuid, user_id uuid, courier_source text, organization_id uuid, group_id uuid,
  event_type text, severity text, started_at timestamptz, last_seen_at timestamptz,
  resolved_at timestamptz, last_latitude double precision, last_longitude double precision,
  details text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not public.admin_check_platform_permission('couriers.read') then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;

  insert into public.courier_monitoring_events
    (user_id,courier_source,organization_id,event_type,severity,last_seen_at,last_latitude,last_longitude,details)
  select p.user_id,'company',p.organization_id,'location_stale',
         case when now()-p.last_seen_at > interval '3 minutes' then 'critical' else 'warning' end,
         p.last_seen_at,p.current_latitude,p.current_longitude,
         case when now()-p.last_seen_at > interval '3 minutes'
              then 'انقطع تحديث الموقع لأكثر من 3 دقائق.'
              else 'لم يصل تحديث للموقع منذ أكثر من 60 ثانية.' end
    from public.delivery_courier_presence p
   where p.is_available and p.last_seen_at < now()-interval '60 seconds'
  on conflict do nothing;

  insert into public.courier_monitoring_events
    (user_id,courier_source,event_type,severity,last_seen_at,last_latitude,last_longitude,details)
  select p.user_id,'platform','location_stale',
         case when now()-p.last_seen_at > interval '3 minutes' then 'critical' else 'warning' end,
         p.last_seen_at,p.current_latitude,p.current_longitude,
         case when now()-p.last_seen_at > interval '3 minutes'
              then 'انقطع تحديث الموقع لأكثر من 3 دقائق.'
              else 'لم يصل تحديث للموقع منذ أكثر من 60 ثانية.' end
    from public.platform_courier_presence p
   where p.is_available and p.last_seen_at < now()-interval '60 seconds'
  on conflict do nothing;

  update public.courier_monitoring_events e
     set severity=case when now()-e.last_seen_at > interval '3 minutes' then 'critical' else 'warning' end,
         details=case when now()-e.last_seen_at > interval '3 minutes'
                      then 'انقطع تحديث الموقع لأكثر من 3 دقائق.'
                      else 'لم يصل تحديث للموقع منذ أكثر من 60 ثانية.' end
   where e.event_type='location_stale' and e.resolved_at is null;

  update public.courier_monitoring_events e
     set resolved_at=now(),details='عاد تحديث الموقع أو أوقف المندوب التوفر.'
   where e.event_type='location_stale' and e.resolved_at is null
     and (
       (e.courier_source='company' and not exists(
          select 1 from public.delivery_courier_presence p
           where p.user_id=e.user_id and p.organization_id=e.organization_id
             and p.is_available and p.last_seen_at < now()-interval '60 seconds'))
       or
       (e.courier_source='platform' and not exists(
          select 1 from public.platform_courier_presence p
           where p.user_id=e.user_id and p.is_available
             and p.last_seen_at < now()-interval '60 seconds'))
     );

  return query
  select e.id,e.user_id,e.courier_source,e.organization_id,e.group_id,e.event_type,e.severity,
         e.started_at,e.last_seen_at,e.resolved_at,e.last_latitude,e.last_longitude,e.details
    from public.courier_monitoring_events e
   where e.resolved_at is null or e.resolved_at > now()-interval '24 hours'
   order by (e.resolved_at is null) desc,e.started_at desc
   limit 150;
end;
$$;

create or replace function public.get_my_courier_geo_status()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'event_type',e.event_type,'severity',e.severity,'started_at',e.started_at,
      'last_seen_at',e.last_seen_at,'details',e.details
    ) order by e.started_at desc)
    from public.courier_monitoring_events e
    where e.user_id=v_user and e.resolved_at is null
  ),'[]'::jsonb);
end;
$$;
revoke all on function public.admin_list_courier_monitoring_events() from public, anon;
revoke all on function public.get_my_courier_geo_status() from public, anon;
grant execute on function public.admin_list_courier_monitoring_events() to authenticated;
grant execute on function public.get_my_courier_geo_status() to authenticated;
