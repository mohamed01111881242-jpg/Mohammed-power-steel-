-- Durable escalation: only unacknowledged alerts older than 15 minutes escalate once.
begin;
create or replace function private.is_platform_admin()
returns boolean language sql stable
as $$
  select auth.uid() is not null
     and auth.uid()=nullif(current_setting('test.platform_admin_id',true),'')::uuid
$$;

do $$
declare
  v_admin uuid:=gen_random_uuid();
  v_supervisor uuid:=gen_random_uuid();
  v_courier_old uuid:=gen_random_uuid();
  v_courier_recent uuid:=gen_random_uuid();
  v_courier_acked uuid:=gen_random_uuid();
  v_group uuid:=gen_random_uuid();
  v_old uuid:=gen_random_uuid();
  v_recent uuid:=gen_random_uuid();
  v_acked uuid:=gen_random_uuid();
  v_count integer;
  v_result boolean;
begin
  insert into auth.users(id,raw_user_meta_data) values
    (v_admin,'{"display_name":"مدير الاختبار"}'),
    (v_supervisor,'{"display_name":"مشرف الاختبار"}'),
    (v_courier_old,'{"display_name":"مندوب قديم"}'),
    (v_courier_recent,'{"display_name":"مندوب حديث"}'),
    (v_courier_acked,'{"display_name":"مندوب أكد"}');
  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by,supervisor_user_id)
  values(v_group,'مجموعة التصعيد','platform',null,v_admin,v_supervisor);
  insert into public.courier_supervisor_attendance_alert_log(
    id,group_id,courier_user_id,supervisor_user_id,work_date,alert_type,created_at,acknowledged_at,acknowledged_by
  ) values
    (v_old,v_group,v_courier_old,v_supervisor,date '2026-12-28','missing_after_grace',now()-interval '20 minutes',null,null),
    (v_recent,v_group,v_courier_recent,v_supervisor,date '2026-12-28','late_checkin',now()-interval '5 minutes',null,null),
    (v_acked,v_group,v_courier_acked,v_supervisor,date '2026-12-28','late_checkin',now()-interval '25 minutes',now()-interval '1 minute',v_supervisor);

  select public.process_courier_supervisor_attendance_escalations(now()) into v_count;
  if v_count<>1 then raise exception 'Expected one eligible escalation, got %',v_count; end if;
  select public.process_courier_supervisor_attendance_escalations(now()+interval '2 minutes') into v_count;
  if v_count<>0 then raise exception 'Escalation must be idempotent, got % new rows',v_count; end if;

  perform set_config('test.platform_admin_id',v_admin::text,true);
  perform set_config('request.jwt.claim.sub',v_admin::text,true);
  select count(*) into v_count from public.admin_list_courier_supervisor_attendance_alerts(date '2026-12-28',null,50)
    where admin_escalated_at is not null and admin_acknowledged_at is null;
  if v_count<>1 then raise exception 'Admin inbox should contain exactly one pending escalation, got %',v_count; end if;

  select public.admin_ack_courier_attendance_escalation(v_old) into v_result;
  if not v_result then raise exception 'Platform admin acknowledgement should succeed'; end if;
  select public.admin_ack_courier_attendance_escalation(v_old) into v_result;
  if not v_result then raise exception 'Admin acknowledgement should be idempotent'; end if;
  if (select acknowledged_at is not null from public.courier_supervisor_attendance_alert_log where id=v_old) then
    raise exception 'Admin acknowledgement must not impersonate supervisor acknowledgement';
  end if;
  if has_function_privilege('authenticated','public.process_courier_supervisor_attendance_escalations(timestamptz)','EXECUTE') then
    raise exception 'Authenticated users must not execute the privileged escalation processor';
  end if;
  if not has_function_privilege('authenticated','public.admin_ack_courier_attendance_escalation(uuid)','EXECUTE') then
    raise exception 'Authenticated role must reach admin acknowledgement RPC for in-function admin authorization';
  end if;

  perform set_config('request.jwt.claim.sub',v_supervisor::text,true);
  begin
    perform public.admin_ack_courier_attendance_escalation(v_old);
    raise exception 'Supervisor must not acknowledge admin escalation';
  exception when insufficient_privilege then
    null;
  end;
end $$;
rollback;
