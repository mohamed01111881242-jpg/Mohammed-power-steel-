-- Separate notification recipient PII access and broadcast sending from report read access.
-- Platform owner remains authorized through private.has_platform_permission().
begin;

alter table public.platform_admin_staff
  drop constraint if exists platform_admin_staff_permissions_allowed;

alter table public.platform_admin_staff
  add constraint platform_admin_staff_permissions_allowed
  check (permissions <@ array[
    'users.read','users.review',
    'organizations.read','organizations.moderate',
    'requests.read','requests.review',
    'subscriptions.read','subscriptions.manage',
    'finance.read','finance.manage',
    'delivery.read','delivery.manage',
    'ai.read','ai.manage',
    'reports.read','notifications.manage','settings.read',
    'transport.read','transport.manage',
    'city.read','city.manage',
    'support.read','support.manage',
    'safety.read','safety.manage',
    'couriers.read','couriers.manage'
  ]::text[]);

do $permission_patch$
declare
  v_definition text;
begin
  v_definition := pg_get_functiondef('public.admin_set_platform_staff(uuid,text[],boolean)'::regprocedure);
  if position('''reports.read'',''settings.read''' in v_definition) = 0 then
    raise exception 'admin_set_platform_staff permission allowlist source changed; refusing unsafe patch';
  end if;
  v_definition := replace(
    v_definition,
    '''reports.read'',''settings.read''',
    '''reports.read'',''notifications.manage'',''settings.read'''
  );
  execute v_definition;

  v_definition := pg_get_functiondef('public.admin_search_notification_recipients(text)'::regprocedure);
  if position('private.has_platform_permission(''reports.read'')' in v_definition) = 0 then
    raise exception 'admin_search_notification_recipients permission guard changed; refusing unsafe patch';
  end if;
  v_definition := replace(
    v_definition,
    'private.has_platform_permission(''reports.read'')',
    'private.has_platform_permission(''notifications.manage'')'
  );
  execute v_definition;

  v_definition := pg_get_functiondef('public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])'::regprocedure);
  if position('private.has_platform_permission(''reports.read'')' in v_definition) = 0 then
    raise exception 'admin_send_platform_notification permission guard changed; refusing unsafe patch';
  end if;
  v_definition := replace(
    v_definition,
    'private.has_platform_permission(''reports.read'')',
    'private.has_platform_permission(''notifications.manage'')'
  );
  execute v_definition;
end
$permission_patch$;

commit;
