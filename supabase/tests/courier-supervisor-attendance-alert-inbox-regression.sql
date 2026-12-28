-- Supervisor alert inbox isolation and acknowledgement authorization regression.
begin;
do $$
declare
  v_supervisor_a uuid:=gen_random_uuid();
  v_supervisor_b uuid:=gen_random_uuid();
  v_courier_a uuid:=gen_random_uuid();
  v_courier_b uuid:=gen_random_uuid();
  v_admin uuid:=gen_random_uuid();
  v_group_a uuid:=gen_random_uuid();
  v_group_b uuid:=gen_random_uuid();
  v_alert_a uuid:=gen_random_uuid();
  v_alert_b uuid:=gen_random_uuid();
  v_count integer;
  v_ack boolean;
begin
  insert into auth.users(id,raw_user_meta_data) values
    (v_supervisor_a,'{}'),(v_supervisor_b,'{}'),
    (v_courier_a,'{"display_name":"مندوب أ"}'),
    (v_courier_b,'{"display_name":"مندوب ب"}'),(v_admin,'{}');

  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by,supervisor_user_id)
  values
    (v_group_a,'مجموعة المشرف أ','platform',null,v_admin,v_supervisor_a),
    (v_group_b,'مجموعة المشرف ب','platform',null,v_admin,v_supervisor_b);

  insert into public.courier_supervisor_attendance_alert_log(id,group_id,courier_user_id,supervisor_user_id,work_date,alert_type)
  values
    (v_alert_a,v_group_a,v_courier_a,v_supervisor_a,date '2026-12-28','late_checkin'),
    (v_alert_b,v_group_b,v_courier_b,v_supervisor_b,date '2026-12-28','missing_after_grace');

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
