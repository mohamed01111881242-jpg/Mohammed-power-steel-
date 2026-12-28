-- Supervisor alert inbox isolation and acknowledgement authorization regression.
begin;
do $$
declare
  v_supervisor_a uuid;
  v_supervisor_b uuid;
  v_alert_a uuid;
  v_alert_b uuid;
  v_count integer;
  v_ack boolean;
begin
  select id into v_supervisor_a from auth.users
   where id in (select supervisor_user_id from public.courier_supervisor_attendance_alert_log)
   order by id limit 1;
  if v_supervisor_a is null then raise exception 'Alert fixture did not create supervisor A'; end if;

  select id into v_supervisor_b from auth.users
   where id in (select supervisor_user_id from public.courier_supervisor_attendance_alert_log)
     and id<>v_supervisor_a order by id limit 1;
  if v_supervisor_b is null then raise exception 'Alert fixture did not create supervisor B'; end if;

  select id into v_alert_a from public.courier_supervisor_attendance_alert_log
   where supervisor_user_id=v_supervisor_a order by created_at limit 1;
  select id into v_alert_b from public.courier_supervisor_attendance_alert_log
   where supervisor_user_id=v_supervisor_b order by created_at limit 1;
  if v_alert_a is null or v_alert_b is null then raise exception 'Expected alert rows for both supervisors'; end if;

  perform set_config('request.jwt.claim.sub',v_supervisor_a::text,true);
  select count(*) into v_count from public.supervisor_list_my_courier_attendance_alerts(date '2026-12-28');
  if v_count<>1 then raise exception 'Supervisor A must see only their one alert, got %',v_count; end if;

  select public.supervisor_ack_courier_attendance_alert(v_alert_b) into v_ack;
  if v_ack then raise exception 'Supervisor A must not acknowledge supervisor B alert'; end if;
  if (select acknowledged_at from public.courier_supervisor_attendance_alert_log where id=v_alert_b) is not null then
    raise exception 'Unauthorized acknowledgement modified supervisor B alert';
  end if;

  select public.supervisor_ack_courier_attendance_alert(v_alert_a) into v_ack;
  if not v_ack then raise exception 'Supervisor A should acknowledge own alert'; end if;
  select public.supervisor_ack_courier_attendance_alert(v_alert_a) into v_ack;
  if not v_ack then raise exception 'Acknowledgement must be idempotent'; end if;
  if not exists(select 1 from public.courier_supervisor_attendance_alert_log
    where id=v_alert_a and acknowledged_at is not null and acknowledged_by=v_supervisor_a) then
    raise exception 'Acknowledgement audit fields were not recorded';
  end if;
end $$;
rollback;
