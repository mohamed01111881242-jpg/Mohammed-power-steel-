-- Disposable-only regression test for membership role and identity escalation.
-- Company owners/admins use a scoped RPC for ordinary team-role management.
-- No synthetic data survives this transaction.
begin;

insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
  created_at, updated_at
) values
(
  'a1000000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'membership-owner-diagnostic@maaref.invalid',
  '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()
),
(
  'a1000000-0000-4000-8000-000000000002',
  '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'membership-admin-diagnostic@maaref.invalid',
  '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()
),
(
  'a1000000-0000-4000-8000-000000000003',
  '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'membership-staff-diagnostic@maaref.invalid',
  '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()
),
(
  'a1000000-0000-4000-8000-000000000004',
  '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'membership-platform-admin-diagnostic@maaref.invalid',
  '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()
)
on conflict (id) do nothing;

insert into public.organizations (id, name, account_type, created_by)
values (
  'a2000000-0000-4000-8000-000000000001',
  'Disposable membership policy diagnostic',
  'company',
  'a1000000-0000-4000-8000-000000000001'
);

insert into public.memberships (id, organization_id, user_id, member_role)
values
(
  'a3000000-0000-4000-8000-000000000001',
  'a2000000-0000-4000-8000-000000000001',
  'a1000000-0000-4000-8000-000000000001',
  'owner'
),
(
  'a3000000-0000-4000-8000-000000000002',
  'a2000000-0000-4000-8000-000000000001',
  'a1000000-0000-4000-8000-000000000002',
  'admin'
),
(
  'a3000000-0000-4000-8000-000000000003',
  'a2000000-0000-4000-8000-000000000001',
  'a1000000-0000-4000-8000-000000000003',
  'staff'
);

insert into public.platform_admins (user_id, note)
values ('a1000000-0000-4000-8000-000000000004', 'Disposable membership role guard test');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000002', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config(
  'request.jwt.claims',
  '{"sub":"a1000000-0000-4000-8000-000000000002","role":"authenticated","email":"membership-admin-diagnostic@maaref.invalid"}',
  true
);

do $admin_guard$
declare
  v_role text;
  v_user_id uuid;
begin
  begin
    update public.memberships
    set member_role = 'owner'
    where id = 'a3000000-0000-4000-8000-000000000002';
    raise exception 'TEST_FAILURE: organization admin self-promotion unexpectedly succeeded';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin self-promotion was rejected';
  end;

  begin
    update public.memberships
    set member_role = 'owner'
    where id = 'a3000000-0000-4000-8000-000000000003';
    raise exception 'TEST_FAILURE: organization admin granted owner to another member';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin could not grant owner directly';
  end;

  begin
    update public.memberships
    set user_id = 'a1000000-0000-4000-8000-000000000004'
    where id = 'a3000000-0000-4000-8000-000000000003';
    raise exception 'TEST_FAILURE: organization admin reassigned a membership';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin could not reassign membership identity';
  end;

  select member_role into v_role
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000002';
  if v_role <> 'admin' then
    raise exception 'TEST_FAILURE: admin membership role changed to %', v_role;
  end if;

  select user_id into v_user_id
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000003';
  if v_user_id <> 'a1000000-0000-4000-8000-000000000003'::uuid then
    raise exception 'TEST_FAILURE: membership user_id changed unexpectedly';
  end if;
end;
$admin_guard$;

-- Admin can manage manager/staff, but cannot grant admin or alter owner/admin rows.
select public.set_organization_member_role(
  'a3000000-0000-4000-8000-000000000003',
  'manager'
);

do $admin_rpc$
declare
  v_role text;
begin
  select member_role into v_role
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000003';
  if v_role <> 'manager' then
    raise exception 'TEST_FAILURE: admin could not assign manager to staff';
  end if;

  begin
    perform public.set_organization_member_role(
      'a3000000-0000-4000-8000-000000000003',
      'admin'
    );
    raise exception 'TEST_FAILURE: organization admin granted admin role';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin cannot grant admin role';
  end;
end;
$admin_rpc$;

-- Owner can grant admin/manager/staff to another non-owner member.
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000001', true);
select set_config(
  'request.jwt.claims',
  '{"sub":"a1000000-0000-4000-8000-000000000001","role":"authenticated","email":"membership-owner-diagnostic@maaref.invalid"}',
  true
);

select public.set_organization_member_role(
  'a3000000-0000-4000-8000-000000000003',
  'admin'
);

do $owner_rpc$
declare
  v_role text;
begin
  select member_role into v_role
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000003';
  if v_role <> 'admin' then
    raise exception 'TEST_FAILURE: owner could not assign admin role';
  end if;
  raise notice 'PASS: owner can assign admin role through scoped RPC';
end;
$owner_rpc$;

-- Trusted platform-admin direct role management remains available.
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000004', true);
select set_config(
  'request.jwt.claims',
  '{"sub":"a1000000-0000-4000-8000-000000000004","role":"authenticated","email":"membership-platform-admin-diagnostic@maaref.invalid"}',
  true
);

update public.memberships
set member_role = 'owner'
where id = 'a3000000-0000-4000-8000-000000000003';

do $platform_admin$
declare
  v_role text;
begin
  select member_role into v_role
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000003';
  if v_role <> 'owner' then
    raise exception 'TEST_FAILURE: trusted platform-admin role change was blocked';
  end if;
  raise notice 'PASS: trusted platform-admin role change remains available';
end;
$platform_admin$;

rollback;
