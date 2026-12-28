-- Admin-only bounded date-range attendance trends and escalation timestamps.
begin;
do $$
declare
  v_admin uuid:=gen_random_uuid();
  v_supervisor uuid:=gen_random_uuid();
  v_courier uuid:=gen_random_uuid();
  v_group uuid:=gen_random_uuid();
  v_count integer;
  v_escalated timestamptz:=now()-interval '1 hour';
  v_seen timestamptz;
begin
  insert into auth.users(id,raw_user_meta_data) values
    (v_admin,'{"display_name":"مدير الاتجاهات"}'),
    (v_supervisor,'{"display_name":"مشرف الاتجاهات"}'),
    (v_courier,'{"display_name":"مندوب الاتجاهات"}');
  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by,supervisor_user_id)
  values(v_group,'مجموعة الاتجاهات','platform',null,v_admin,v_supervisor);
  insert into public.courier_supervisor_attendance_alert_log(
    group_id,courier_user_id,supervisor_user_id,work_date,alert_type,created_at,acknowledged_at,admin_escalated_at
  ) values(v_group,v_courier,v_supervisor,current_date,'missing_after_grace',now()-interval '2 hours',now()-interval '90 minutes',v_escalated);

  perform set_config('test.platform_admin_id',v_admin::text,true);
  perform set_config('request.jwt.claim.sub',v_admin::text,true);
  select count(*) into v_count
  from public.admin_list_courier_supervisor_attendance_trends(current_date,current_date,null,100);
  if v_count<>1 then raise exception 'Admin should receive one trend row, got %',v_count; end if;
  select admin_escalated_at into v_seen
  from public.admin_list_courier_supervisor_attendance_trends(current_date,current_date,null,100);
  if v_seen is distinct from v_escalated then raise exception 'Trend result must include the escalation timestamp'; end if;

  select count(*) into v_count
  from public.admin_list_courier_supervisor_attendance_trends(current_date,current_date,true,100);
  if v_count<>1 then raise exception 'Acknowledged filter should include the acknowledged row'; end if;
  select count(*) into v_count
  from public.admin_list_courier_supervisor_attendance_trends(current_date-1,current_date-1,null,100);
  if v_count<>0 then raise exception 'Date range must exclude rows outside the selected range'; end if;

  begin
    perform * from public.admin_list_courier_supervisor_attendance_trends(current_date-90,current_date,null,100);
    raise exception 'Ranges longer than 90 days must be rejected';
  exception when invalid_parameter_value then null;
  end;

  perform set_config('request.jwt.claim.sub',v_supervisor::text,true);
  begin
    perform * from public.admin_list_courier_supervisor_attendance_trends(current_date,current_date,null,100);
    raise exception 'Non-admin must not read platform-wide trend rows';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
