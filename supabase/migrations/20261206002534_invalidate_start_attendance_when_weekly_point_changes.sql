-- If the admin changes the assigned weekly geofence, invalidate today's earlier check-in and pause availability again.
create or replace function private.pause_courier_until_start_checkin()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
 if tg_op='UPDATE' and (
  old.latitude is distinct from new.latitude or old.longitude is distinct from new.longitude or
  old.radius_m is distinct from new.radius_m or old.courier_source is distinct from new.courier_source or
  old.organization_id is distinct from new.organization_id or old.active_from is distinct from new.active_from or
  old.active_until is distinct from new.active_until
 ) then
  delete from public.courier_start_attendance where assignment_id=new.id and work_date=v_today;
 end if;
 if new.is_active and v_today between new.active_from and new.active_until then
  if new.courier_source='company' then
   update public.delivery_courier_presence set is_available=false,updated_at=now()
   where user_id=new.user_id and organization_id=new.organization_id;
  else
   update public.platform_courier_presence set is_available=false,updated_at=now() where user_id=new.user_id;
  end if;
 end if;
 return new;
end;
$$;
