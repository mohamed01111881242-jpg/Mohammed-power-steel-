-- Separate permission for sending platform-wide or targeted notifications.
-- This migration updates existing function definitions in place without changing staff assignments.

do $migration$
declare
  v_definition text;
  v_updated text;
begin
  select pg_get_functiondef('public.admin_set_platform_staff(uuid,text[],boolean)'::regprocedure)
    into v_definition;
  if v_definition is null then
    raise exception 'admin_set_platform_staff(uuid,text[],boolean) is missing';
  end if;
  if position('notifications.send' in v_definition) = 0 then
    v_updated := replace(
      v_definition,
      '''reports.read'',''settings.read'',''transport.read''',
      '''reports.read'',''settings.read'',''notifications.send'',''transport.read'''
    );
    if v_updated = v_definition then
      raise exception 'Could not safely extend the platform staff permission allow-list';
    end if;
    execute v_updated;
  end if;

  select pg_get_functiondef(
    'public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])'::regprocedure
  ) into v_definition;
  if v_definition is null then
    raise exception 'admin_send_platform_notification signature is missing';
  end if;
  if position('has_platform_permission(''notifications.send'')' in v_definition) = 0 then
    v_updated := replace(
      v_definition,
      'has_platform_permission(''reports.read'')',
      'has_platform_permission(''notifications.send'')'
    );
    if v_updated = v_definition then
      raise exception 'Could not safely replace the notification authorization check';
    end if;
    execute v_updated;
  end if;
end
$migration$;
