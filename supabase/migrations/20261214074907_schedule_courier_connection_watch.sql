
create or replace function private.refresh_courier_stale_events()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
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
end;
$$;
revoke all on function private.refresh_courier_stale_events() from public, anon, authenticated;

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
  perform private.refresh_courier_stale_events();
  return query
  select e.id,e.user_id,e.courier_source,e.organization_id,e.group_id,e.event_type,e.severity,
         e.started_at,e.last_seen_at,e.resolved_at,e.last_latitude,e.last_longitude,e.details
    from public.courier_monitoring_events e
   where e.resolved_at is null or e.resolved_at > now()-interval '24 hours'
   order by (e.resolved_at is null) desc,e.started_at desc
   limit 150;
end;
$$;
revoke all on function public.admin_list_courier_monitoring_events() from public, anon;
grant execute on function public.admin_list_courier_monitoring_events() to authenticated;
