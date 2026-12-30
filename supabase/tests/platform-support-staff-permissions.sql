-- Disposable-only runtime regression for delegated platform support permissions.
-- Runs inside the local CI Supabase database and rolls back all synthetic rows.
begin;

insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
(
  'b1000000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','platform-support-owner@maaref.invalid',
  '',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
),
(
  'b1000000-0000-4000-8000-000000000002',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','platform-support-agent@maaref.invalid',
  '',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
),
(
  'b1000000-0000-4000-8000-000000000003',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','platform-support-outsider@maaref.invalid',
  '',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
)
on conflict (id) do nothing;

insert into public.platform_admins(user_id,note)
values ('b1000000-0000-4000-8000-000000000001','Disposable support permission regression');

-- Keep the disposable SQL session as postgres for protected-table assertions;
-- auth.uid() still reads the synthetic JWT claims below.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims',
  '{"sub":"b1000000-0000-4000-8000-000000000001","role":"authenticated","email":"platform-support-owner@maaref.invalid"}',true);

-- Both new permissions must pass the owner RPC and the table constraint.
select public.admin_set_platform_staff(
  'b1000000-0000-4000-8000-000000000002',
  array['support.read','support.manage','transport.read','transport.manage','city.read','city.manage','safety.read','safety.manage','couriers.read','couriers.manage','finance.manage']::text[],
  true
);

-- Inspect protected tables as postgres while evaluating the delegated employee identity.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims',
  '{"sub":"b1000000-0000-4000-8000-000000000002","role":"authenticated","email":"platform-support-agent@maaref.invalid"}',true);
do $support_permissions$
begin
  if not private.has_platform_permission('support.read') then
    raise exception 'TEST_FAILURE: active support.read permission was not recognized';
  end if;
  if not private.has_platform_permission('support.manage') then
    raise exception 'TEST_FAILURE: active support.manage permission was not recognized';
  end if;
  if not private.has_platform_permission('transport.manage')
     or not private.has_platform_permission('city.manage')
     or not private.has_platform_permission('safety.manage')
     or not private.has_platform_permission('couriers.manage')
     or not private.has_platform_permission('finance.manage') then
    raise exception 'TEST_FAILURE: existing transport/city/safety/courier/finance permission domains were not preserved';
  end if;
  if not exists (
    select 1 from public.platform_admin_staff
    where user_id='b1000000-0000-4000-8000-000000000002'
      and is_active and permissions @> array['support.read','support.manage','transport.read','transport.manage','city.read','city.manage','safety.read','safety.manage','couriers.read','couriers.manage','finance.manage']::text[]
  ) then
    raise exception 'TEST_FAILURE: support permissions were not persisted';
  end if;
  if not exists (
    select 1 from public.platform_admin_audit_log
    where actor_user_id='b1000000-0000-4000-8000-000000000001'
      and entity_id='b1000000-0000-4000-8000-000000000002'
      and action='platform_staff_upsert'
  ) then
    raise exception 'TEST_FAILURE: platform staff audit record was not written';
  end if;
  raise notice 'PASS: owner granted both support permissions and audit was recorded';
end;
$support_permissions$;

-- Restore owner identity before exercising the owner-only management RPC.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims',
  '{"sub":"b1000000-0000-4000-8000-000000000001","role":"authenticated","email":"platform-support-owner@maaref.invalid"}',true);

-- The owner RPC must reject duplicate and unknown permissions.
do $invalid_permissions$
begin
  begin
    perform public.admin_set_platform_staff(
      'b1000000-0000-4000-8000-000000000002',
      array['support.read','support.read']::text[],true
    );
    raise exception 'TEST_FAILURE: duplicate support permission was accepted';
  exception when others then
    if sqlerrm not like 'Duplicate permissions are not allowed%' then raise; end if;
  end;
  begin
    perform public.admin_set_platform_staff(
      'b1000000-0000-4000-8000-000000000002',
      array['support.root']::text[],true
    );
    raise exception 'TEST_FAILURE: unknown support permission was accepted';
  exception when others then
    if sqlerrm not like 'Unsupported platform permission%' then raise; end if;
  end;
  begin
    perform public.admin_set_platform_staff(
      'b1000000-0000-4000-8000-000000000001',
      array['support.read']::text[],true
    );
    raise exception 'TEST_FAILURE: platform owner was assignable as staff';
  exception when others then
    if sqlerrm not like 'The platform owner cannot be managed as staff%' then raise; end if;
  end;
  raise notice 'PASS: duplicate, unknown and owner-target permissions were rejected';
end;
$invalid_permissions$;

-- Verify the exact public permission probe used by the support RPCs as the staff identity.
set local role authenticated;
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims',
  '{"sub":"b1000000-0000-4000-8000-000000000002","role":"authenticated","email":"platform-support-agent@maaref.invalid"}',true);

do $support_probe$
begin
  if not public.admin_check_platform_permission('support.read') then
    raise exception 'TEST_FAILURE: support RPC permission probe rejected support.read';
  end if;
  if not public.admin_check_platform_permission('support.manage') then
    raise exception 'TEST_FAILURE: support RPC permission probe rejected support.manage';
  end if;
  if not public.admin_check_platform_permission('transport.manage')
     or not public.admin_check_platform_permission('city.manage')
     or not public.admin_check_platform_permission('safety.manage')
     or not public.admin_check_platform_permission('couriers.manage')
     or not public.admin_check_platform_permission('finance.manage') then
    raise exception 'TEST_FAILURE: public permission probe rejected an existing platform permission domain';
  end if;
  raise notice 'PASS: support RPC permission probe recognizes delegated support permissions';
end;
$support_probe$;

-- Return to owner identity to deactivate the delegated staff account.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims',
  '{"sub":"b1000000-0000-4000-8000-000000000001","role":"authenticated","email":"platform-support-owner@maaref.invalid"}',true);

-- Deactivation must immediately remove delegated support authorization.
select public.admin_set_platform_staff(
  'b1000000-0000-4000-8000-000000000002',
  array['support.read','support.manage']::text[],
  false
);
reset role;
-- Evaluate the deactivated employee's identity, not the owner's identity.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims',
  '{"sub":"b1000000-0000-4000-8000-000000000002","role":"authenticated","email":"platform-support-agent@maaref.invalid"}',true);
do $deactivated$
begin
  if private.has_platform_permission('support.read') then
    raise exception 'TEST_FAILURE: inactive support staff retained support.read';
  end if;
  if private.has_platform_permission('support.manage') then
    raise exception 'TEST_FAILURE: inactive support staff retained support.manage';
  end if;
  if private.has_platform_permission('couriers.manage')
     or private.has_platform_permission('safety.manage')
     or private.has_platform_permission('transport.manage')
     or private.has_platform_permission('finance.manage') then
    raise exception 'TEST_FAILURE: inactive staff retained an operational or financial permission';
  end if;
  raise notice 'PASS: deactivated support staff lost both permissions';
end;
$deactivated$;

-- A normal authenticated user cannot use the owner-only staff management RPC.
set local role authenticated;
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000003',true);
select set_config('request.jwt.claims',
  '{"sub":"b1000000-0000-4000-8000-000000000003","role":"authenticated","email":"platform-support-outsider@maaref.invalid"}',true);

do $non_owner$
begin
  begin
    perform public.admin_set_platform_staff(
      'b1000000-0000-4000-8000-000000000002',
      array['support.read']::text[],true
    );
    raise exception 'TEST_FAILURE: non-owner managed platform staff';
  exception when others then
    if sqlerrm not like 'Platform owner access required%' then raise; end if;
  end;
  raise notice 'PASS: non-owner cannot grant platform support permissions';
end;
$non_owner$;

rollback;
