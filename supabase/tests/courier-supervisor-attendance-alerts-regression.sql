-- Deterministic regression for supervisor-only late/missing check-in alerts and deduplication.
begin;
create table if not exists public.test_queued_notifications(
  id bigserial primary key,
  user_id uuid not null,
  notification_key text not null,
  title text not null,
  body text not null,
  payload jsonb not null
);
create or replace function private.queue_maaref_notification(
  p_user_id uuid,p_key text,p_category text,p_title text,p_body text,p_link text,p_payload jsonb
) returns void language plpgsql security definer set search_path='' as $$
begin
  insert into public.test_queued_notifications(user_id,notification_key,title,body,payload)
  values(p_user_id,p_key,p_title,p_body,coalesce(p_payload,'{}'::jsonb))
  on conflict do nothing;
end;
$$;

do $$
declare
  v_supervisor_a uuid:=gen_random_uuid();
  v_supervisor_b uuid:=gen_random_uuid();
  v_courier_late uuid:=gen_random_uuid();
  v_courier_missing uuid:=gen_random_uuid();
  v_courier_other uuid:=gen_random_uuid();
  v_admin uuid:=gen_random_uuid();
  v_group_a uuid:=gen_random_uuid();
  v_group_b uuid:=gen_random_uuid();
  v_assignment_late uuid:=gen_random_uuid();
  v_assignment_missing uuid:=gen_random_uuid();
  v_assignment_other uuid:=gen_random_uuid();
  v_count integer;
begin
  insert into auth.users(id,raw_user_meta_data) values
    (v_supervisor_a,'{}'),(v_supervisor_b,'{}'),
    (v_courier_late,'{"display_name":"مندوب متأخر"}'),
    (v_courier_missing,'{"display_name":"مندوب غائب"}'),
    (v_courier_other,'{"display_name":"مندوب مجموعة أخرى"}'),(v_admin,'{}');

  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by,supervisor_user_id,
    shift_start_place_label,shift_start_latitude,shift_start_longitude,shift_start_radius_m,shift_start_time)
  values
    (v_group_a,'مجموعة المشرف أ','platform',null,v_admin,v_supervisor_a,'نقطة أ',30.0444,31.2357,100,'09:00'),
    (v_group_b,'مجموعة المشرف ب','platform',null,v_admin,v_supervisor_b,'نقطة ب',30.1,31.3,100,'10:00');
  insert into public.courier_zone_group_members(group_id,user_id)
  values(v_group_a,v_courier_late),(v_group_a,v_courier_missing),(v_group_b,v_courier_other);

  insert into public.courier_start_assignments(id,user_id,courier_source,organization_id,place_label,latitude,longitude,
    radius_m,start_time,active_from,active_until,is_active,created_by)
  values
    (v_assignment_late,v_courier_late,'platform',null,'نقطة أ',30.0444,31.2357,100,'09:00',date '2026-12-28',date '2026-12-28',true,v_admin),
    (v_assignment_missing,v_courier_missing,'platform',null,'نقطة أ',30.0444,31.2357,100,'09:00',date '2026-12-28',date '2026-12-28',true,v_admin),
    (v_assignment_other,v_courier_other,'platform',null,'نقطة ب',30.1,31.3,100,'10:00',date '2026-12-28',date '2026-12-28',true,v_admin);

  insert into public.courier_start_attendance(assignment_id,user_id,work_date,latitude,longitude,distance_m,status)
  values(v_assignment_late,v_courier_late,date '2026-12-28',30.0444,31.2357,15,'late');

  select public.process_courier_supervisor_attendance_alerts('2026-12-28 09:15:00+02'::timestamptz) into v_count;
  if v_count<>2 then raise exception 'Expected two alerts (late + missing), got %',v_count; end if;
  if (select count(*) from public.test_queued_notifications where user_id=v_supervisor_a)<>2 then
    raise exception 'Assigned supervisor must receive both group alerts';
  end if;
  if exists(select 1 from public.test_queued_notifications where user_id<>v_supervisor_a) then
    raise exception 'Alerts leaked to a different supervisor';
  end if;
  if not exists(select 1 from public.test_queued_notifications where user_id=v_supervisor_a and notification_key like 'courier_supervisor_late:%') then
    raise exception 'Late check-in alert was not queued';
  end if;
  if not exists(select 1 from public.test_queued_notifications where user_id=v_supervisor_a and notification_key like 'courier_supervisor_missing:%') then
    raise exception 'Missing attendance alert was not queued';
  end if;

  select public.process_courier_supervisor_attendance_alerts('2026-12-28 09:16:00+02'::timestamptz) into v_count;
  if v_count<>0 then raise exception 'Duplicate alerts must be suppressed, got %',v_count; end if;
  if (select count(*) from public.test_queued_notifications)<>2 then
    raise exception 'Alert queue contains duplicate or leaked notifications';
  end if;
end $$;
rollback;
