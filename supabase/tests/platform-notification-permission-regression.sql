-- Regression assertions for dedicated platform notification permission.
do $test$
declare
  v_staff text;
  v_send text;
begin
  select pg_get_functiondef('public.admin_set_platform_staff(uuid,text[],boolean)'::regprocedure)
    into v_staff;
  select pg_get_functiondef(
    'public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])'::regprocedure
  ) into v_send;

  if position('notifications.send' in v_staff) = 0 then
    raise exception 'Staff permission allow-list does not include notifications.send';
  end if;
  if position('has_platform_permission(''notifications.send'')' in v_send) = 0 then
    raise exception 'Notification sending does not require notifications.send';
  end if;
  if position('has_platform_permission(''reports.read'')' in v_send) > 0 then
    raise exception 'reports.read must not authorize notification sending';
  end if;
end
$test$;
