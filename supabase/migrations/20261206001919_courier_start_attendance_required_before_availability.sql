-- Require geofenced start attendance before a courier can become available.
create or replace function private.pause_courier_until_start_checkin()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
 if new.is_active and v_today between new.active_from and new.active_until then
  if new.courier_source='company' then
   update public.delivery_courier_presence set is_available=false,updated_at=now()
   where user_id=new.user_id and organization_id=new.organization_id;
  else
   update public.platform_courier_presence set is_available=false,updated_at=now()
   where user_id=new.user_id;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists trg_pause_courier_until_start_checkin on public.courier_start_assignments;
create trigger trg_pause_courier_until_start_checkin
after insert or update of is_active,active_from,active_until,latitude,longitude on public.courier_start_assignments
for each row execute function private.pause_courier_until_start_checkin();

create or replace function private.guard_courier_start_attendance_before_availability()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
 v_today date := (now() at time zone 'Africa/Cairo')::date;
 v_assignment public.courier_start_assignments%rowtype;
 v_start time;
 v_was_available boolean:=false;
begin
 if tg_op='UPDATE' then v_was_available:=old.is_available; end if;
 if not new.is_available or v_was_available then return new; end if;
 if tg_table_name='delivery_courier_presence' then
  select * into v_assignment from public.courier_start_assignments a
  where a.user_id=new.user_id and a.courier_source='company' and a.organization_id=new.organization_id
   and a.is_active and v_today between a.active_from and a.active_until limit 1;
 elsif tg_table_name='platform_courier_presence' then
  select * into v_assignment from public.courier_start_assignments a
  where a.user_id=new.user_id and a.courier_source='platform' and a.is_active
   and v_today between a.active_from and a.active_until limit 1;
 end if;
 if v_assignment.id is null then return new; end if;
 v_start:=private.courier_shift_start_time(v_assignment.user_id,v_assignment.courier_source,
  v_assignment.organization_id,v_today,v_assignment.start_time);
 if v_start is null then return new; end if;
 if not exists(select 1 from public.courier_start_attendance atn
  where atn.assignment_id=v_assignment.id and atn.work_date=v_today) then
  raise exception 'يجب تسجيل الحضور من نقطة بداية العمل المحددة قبل تفعيل استقبال المهام';
 end if;
 return new;
end;
$$;
drop trigger if exists trg_guard_delivery_start_attendance on public.delivery_courier_presence;
create trigger trg_guard_delivery_start_attendance
before insert or update of is_available on public.delivery_courier_presence
for each row execute function private.guard_courier_start_attendance_before_availability();
drop trigger if exists trg_guard_platform_start_attendance on public.platform_courier_presence;
create trigger trg_guard_platform_start_attendance
before insert or update of is_available on public.platform_courier_presence
for each row execute function private.guard_courier_start_attendance_before_availability();
