-- Platform admin can audit all supervisor attendance alerts; non-admins cannot.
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
  v_supervisor_a uuid:=gen_random_uuid();
  v_supervisor_b uuid:=gen_random_uuid();
  v_courier_a uuid:=gen_random_uuid();
  v_courier_b uuid:=gen_random_uuid();
  v_group_a uuid:=gen_random_uuid();
  v_group_b uuid:=gen_random_uuid();
  v_alert_a uuid:=gen_random_uuid();
  v_alert_b uuid:=gen_random_uuid();
  v_count integer;
begin
  insert into auth.users(id,raw_user_meta_data) values
    (v_admin,'{"display_name":"مدير الاختبار"}'),
    (v_supervisor_a,'{"display_name":"مشرف أ"}'),
    (v_supervisor_b,'{"display_name":"مشرف ب"}'),
    (v_courier_a,'{"display_name":"مندوب أ"}'),
    (v_courier_b,'{"display_name":"مندوب ب"}');

  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by,supervisor_user_id)
  values
    (v_group_a,'مجموعة أ','platform',null,v_admin,v_supervisor_a),
    (v_group_b,'مجموعة ب','platform',null,v_admin,v_supervisor_b);

  insert into public.courier_supervisor_attendance_alert_log(id,group_id,courier_user_id,supervisor_user_id,work_date,alert_type,acknowledged_at,acknowledged_by)
  values
    (v_alert_a,v_group_a,v_courier_a,v_supervisor_a,date '2026-12-28','late_checkin',now(),v_supervisor_a),
    (v_alert_b,v_group_b,v_courier_b,v_supervisor_b,date '2026-12-28','missing_after_grace',null,null);

  perform set_config('test.platform_admin_id',v_admin::text,true);
  perform set_config('request.jwt.claim.sub',v_admin::text,true);
  select count(*) into v_count
  from public.admin_list_courier_supervisor_attendance_alerts(date '2026-12-28',null,50);
  if v_count<>2 then raise exception 'Platform admin must see both groups, got %',v_count; end if;

  select count(*) into v_count
  from public.admin_list_courier_supervisor_attendance_alerts(date '2026-12-28',true,50);
  if v_count<>1 then raise exception 'Acknowledged filter should return one row, got %',v_count; end if;

  select count(*) into v_count
  from public.admin_list_courier_supervisor_attendance_alerts(date '2026-12-28',false,50);
  if v_count<>1 then raise exception 'Unacknowledged filter should return one row, got %',v_count; end if;

  perform set_config('request.jwt.claim.sub',v_supervisor_a::text,true);
  begin
    perform * from public.admin_list_courier_supervisor_attendance_alerts(date '2026-12-28',null,50);
    raise exception 'Supervisor must not access platform-wide alert oversight';
  exception when insufficient_privilege then
    null;
  end;
end $$;
rollback;
