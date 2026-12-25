create table if not exists public.admin_courier_location_history (
 id bigint generated always as identity primary key,
 courier_user_id uuid not null,
 organization_id uuid,
 courier_type text not null check (courier_type in ('company','free')),
 latitude double precision not null,
 longitude double precision not null,
 city text,
 recorded_at timestamptz not null default now()
);
create index if not exists admin_courier_location_history_user_time_idx
 on public.admin_courier_location_history(courier_user_id, recorded_at desc);
revoke all on public.admin_courier_location_history from anon, authenticated;

create or replace function public.capture_admin_courier_location_history()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.current_latitude is not null and new.current_longitude is not null
    and (tg_op='INSERT' or new.current_latitude is distinct from old.current_latitude
         or new.current_longitude is distinct from old.current_longitude) then
   insert into public.admin_courier_location_history(courier_user_id,organization_id,courier_type,latitude,longitude,city,recorded_at)
   values(new.user_id, case when tg_table_name='delivery_courier_presence' then new.organization_id else null end,
          case when tg_table_name='delivery_courier_presence' then 'company' else 'free' end,
          new.current_latitude,new.current_longitude,new.current_city,coalesce(new.last_seen_at,now()));
 end if;
 return new;
end $$;

drop trigger if exists capture_company_courier_location_history on public.delivery_courier_presence;
create trigger capture_company_courier_location_history
 after insert or update of current_latitude,current_longitude on public.delivery_courier_presence
 for each row execute function public.capture_admin_courier_location_history();

drop trigger if exists capture_free_courier_location_history on public.platform_courier_presence;
create trigger capture_free_courier_location_history
 after insert or update of current_latitude,current_longitude on public.platform_courier_presence
 for each row execute function public.capture_admin_courier_location_history();

create or replace function public.admin_get_courier_control_detail(
 p_user_id uuid, p_courier_type text, p_organization_id uuid default null
) returns jsonb
language plpgsql stable security definer set search_path=''
as $$
declare result jsonb; prof jsonb; presence jsonb; tasks jsonb; events jsonb; reliability jsonb; wallet jsonb; locations jsonb;
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'Platform admin access required' using errcode='42501';
 end if;
 if p_user_id is null or p_courier_type not in ('company','free') then
  raise exception 'Invalid courier selection' using errcode='22023';
 end if;

 if p_courier_type='company' then
  select to_jsonb(x) into prof from (
   select cp.courier_user_id as user_id, cp.display_name, cp.phone, cp.vehicle_type, cp.vehicle_model,
          cp.vehicle_color, cp.vehicle_plate, cp.service_areas, cp.company_status,
          o.id as organization_id, o.name as organization_name, u.email, cp.created_at
   from public.delivery_courier_profiles cp
   join public.organizations o on o.id=cp.organization_id
   join auth.users u on u.id=cp.courier_user_id
   where cp.courier_user_id=p_user_id and (p_organization_id is null or cp.organization_id=p_organization_id)
   order by cp.updated_at desc limit 1
  ) x;
  select to_jsonb(x) into presence from (
   select is_available,current_city,current_latitude,current_longitude,last_seen_at,updated_at
   from public.delivery_courier_presence where user_id=p_user_id
    and (p_organization_id is null or organization_id=p_organization_id)
   order by last_seen_at desc nulls last limit 1
  ) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.offered_at desc),'[]'::jsonb) into tasks from (
   select a.id as assignment_id,a.delivery_request_id,a.status,a.offered_at,a.responded_at,a.picked_up_at,a.delivered_at,a.updated_at,
          r.title,r.city,r.details,r.status as request_status,r.delivery_fee_egp
   from public.delivery_courier_assignments a
   left join public.service_requests r on r.id=a.delivery_request_id
   where a.courier_user_id=p_user_id and (p_organization_id is null or a.provider_organization_id=p_organization_id)
   order by a.offered_at desc limit 50
  ) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) into events from (
   select e.event_type,e.event_details,e.created_at,e.assignment_id
   from public.delivery_assignment_events e
   join public.delivery_courier_assignments a on a.id=e.assignment_id
   where a.courier_user_id=p_user_id and (p_organization_id is null or a.provider_organization_id=p_organization_id)
   order by e.created_at desc limit 100
  ) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) into reliability from (
   select event_type,impact,reason,status,created_at,reviewed_at
   from public.courier_reliability_events where courier_user_id=p_user_id
    and (p_organization_id is null or organization_id=p_organization_id)
   order by created_at desc limit 50
  ) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) into wallet from (
   select entry_type,amount_egp,status,description,created_at
   from public.courier_wallet_ledger where courier_user_id=p_user_id
    and (p_organization_id is null or organization_id=p_organization_id)
   order by created_at desc limit 50
  ) x;
 else
  select to_jsonb(x) into prof from (
   select p.user_id,p.display_name,p.phone,p.vehicle_type,p.service_areas,p.approval_status,p.review_note,p.created_at,u.email
   from public.platform_courier_profiles p join auth.users u on u.id=p.user_id
   where p.user_id=p_user_id
  ) x;
  select to_jsonb(x) into presence from (
   select is_available,current_city,current_latitude,current_longitude,location_permission,last_seen_at,updated_at
   from public.platform_courier_presence where user_id=p_user_id
  ) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.offered_at desc),'[]'::jsonb) into tasks from (
   select a.id as assignment_id,a.delivery_request_id,a.status,a.offered_at,a.responded_at,a.picked_up_at,a.delivered_at,a.updated_at,
          r.title,r.city,r.details,r.status as request_status,r.delivery_fee_egp
   from public.platform_delivery_assignments a
   left join public.service_requests r on r.id=a.delivery_request_id
   where a.courier_user_id=p_user_id order by a.offered_at desc limit 50
  ) x;
  events := '[]'::jsonb;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) into reliability from (
   select event_type,impact,reason,status,created_at,reviewed_at
   from public.courier_reliability_events where courier_user_id=p_user_id and organization_id is null
   order by created_at desc limit 50
  ) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) into wallet from (
   select entry_type,amount_egp,status,description,created_at
   from public.platform_courier_wallet_ledger where courier_user_id=p_user_id
   order by created_at desc limit 50
  ) x;
 end if;

 select coalesce(jsonb_agg(to_jsonb(x) order by x.recorded_at desc),'[]'::jsonb) into locations from (
  select latitude,longitude,city,recorded_at from public.admin_courier_location_history
  where courier_user_id=p_user_id and (p_courier_type='free' or p_organization_id is null or organization_id=p_organization_id)
  order by recorded_at desc limit 100
 ) x;
 result := jsonb_build_object('profile',coalesce(prof,'{}'::jsonb),'presence',coalesce(presence,'{}'::jsonb),
  'tasks',coalesce(tasks,'[]'::jsonb),'events',coalesce(events,'[]'::jsonb),
  'reliability',coalesce(reliability,'[]'::jsonb),'wallet',coalesce(wallet,'[]'::jsonb),
  'locations',coalesce(locations,'[]'::jsonb));
 return result;
end $$;
revoke all on function public.admin_get_courier_control_detail(uuid,text,uuid) from public, anon;
grant execute on function public.admin_get_courier_control_detail(uuid,text,uuid) to authenticated;
