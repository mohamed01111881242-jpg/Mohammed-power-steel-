-- Disposable local PostgreSQL only. Proves reports.read cannot search recipients or broadcast.
\set ON_ERROR_STOP on
begin;

insert into auth.users(
  id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) values
(
  'a1000000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','reports-only-fixture@example.invalid','',
  now(),'{}'::jsonb,'{}'::jsonb,now(),now()
),
(
  'a1000000-0000-4000-8000-000000000002',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','platform-owner-fixture@example.invalid','',
  now(),'{}'::jsonb,'{}'::jsonb,now(),now()
)
on conflict(id) do nothing;

insert into public.platform_admins(user_id,note)
values('a1000000-0000-4000-8000-000000000002','Disposable permission boundary test')
on conflict(user_id) do nothing;

insert into public.platform_admin_staff(user_id,permissions,is_active,granted_by)
values(
  'a1000000-0000-4000-8000-000000000001',
  array['reports.read']::text[],
  true,
  'a1000000-0000-4000-8000-000000000002'
)
on conflict(user_id) do update
set permissions=excluded.permissions,is_active=excluded.is_active,granted_by=excluded.granted_by;

set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);

do $reports_only$
declare v_denied boolean := false;
begin
  if not private.has_platform_permission('reports.read') then
    raise exception 'Fixture reports.read permission was not recognized';
  end if;
  if private.has_platform_permission('notifications.manage') then
    raise exception 'reports.read unexpectedly grants notifications.manage';
  end if;

  begin
    perform * from public.admin_search_notification_recipients('fixture');
  exception when others then
    v_denied := sqlerrm = 'غير مصرح لك بالبحث عن المستلمين';
  end;
  if not v_denied then
    raise exception 'reports.read staff was not denied recipient search';
  end if;

  v_denied := false;
  begin
    perform public.admin_send_platform_notification(
      'all',null,null,'Fixture test','Must not send','/',array['in_app']::text[]
    );
  exception when others then
    v_denied := sqlerrm = 'غير مصرح لك بإرسال الإشعارات';
  end;
  if not v_denied then
    raise exception 'reports.read staff was not denied platform broadcast';
  end if;
end
$reports_only$;

select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000002',true);
do $owner_access$
begin
  if not private.has_platform_permission('notifications.manage') then
    raise exception 'Platform owner lost notification management access';
  end if;
end
$owner_access$;

-- Verify the owner can actually assign the new permission through the supported RPC.
select public.admin_set_platform_staff(
  'a1000000-0000-4000-8000-000000000001',
  array['notifications.manage']::text[],
  true
);

select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);
do $assigned_permission$
begin
  if not private.has_platform_permission('notifications.manage') then
    raise exception 'Owner assignment did not grant notifications.manage';
  end if;
  if private.has_platform_permission('reports.read') then
    raise exception 'notifications.manage unexpectedly grants reports.read';
  end if;
end
$assigned_permission$;

reset role;
rollback;
