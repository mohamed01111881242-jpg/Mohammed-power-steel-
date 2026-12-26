-- Disposable-only regression test for membership role and identity escalation.
-- An organization admin must not change their own role, grant owner to another
-- member, or reassign a membership. The trusted platform-admin path remains valid.
-- All synthetic Auth, organization, membership, and platform-admin rows roll back.
begin;

insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
  created_at, updated_at
) values
(
  'a1000000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'membership-admin-diagnostic@maaref.invalid',
  '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()
),
(
  'a1000000-0000-4000-8000-000000000002',
  '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'membership-staff-diagnostic@maaref.invalid',
  '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()
),
(
  'a1000000-0000-4000-8000-000000000003',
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
  'admin'
),
(
  'a3000000-0000-4000-8000-000000000002',
  'a2000000-0000-4000-8000-000000000001',
  'a1000000-0000-4000-8000-000000000002',
  'staff'
),
(
  'a3000000-0000-4000-8000-000000000003',
  'a2000000-0000-4000-8000-000000000001',
  'a1000000-0000-4000-8000-000000000003',
  'admin'
);

insert into public.platform_admins (user_id, note)
values ('a1000000-0000-4000-8000-000000000003', 'Disposable membership role guard test');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config(
  'request.jwt.claims',
  '{"sub":"a1000000-0000-4000-8000-000000000001","role":"authenticated","email":"membership-admin-diagnostic@maaref.invalid"}',
  true
);

do $diagnostic$
declare
  v_role text;
  v_user_id uuid;
begin
  begin
    update public.memberships
    set member_role = 'owner'
    where id = 'a3000000-0000-4000-8000-000000000001';
    raise exception 'TEST_FAILURE: organization admin self-promotion unexpectedly succeeded';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin self-promotion was rejected';
  end;

  select member_role into v_role
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000001';
  if v_role <> 'admin' then
    raise exception 'TEST_FAILURE: admin membership role changed to %', v_role;
  end if;

  begin
    update public.memberships
    set member_role = 'owner'
    where id = 'a3000000-0000-4000-8000-000000000002';
    raise exception 'TEST_FAILURE: organization admin granted owner to another member';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin could not grant owner to another member';
  end;

  begin
    update public.memberships
    set user_id = 'a1000000-0000-4000-8000-000000000003'
    where id = 'a3000000-0000-4000-8000-000000000002';
    raise exception 'TEST_FAILURE: organization admin reassigned a membership';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin could not reassign membership identity';
  end;

  select user_id into v_user_id
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000002';
  if v_user_id <> 'a1000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'TEST_FAILURE: membership user_id changed unexpectedly';
  end if;
end;
$diagnostic$;

-- Verify that the existing trusted platform-admin role-management path remains usable.
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000003', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config(
  'request.jwt.claims',
  '{"sub":"a1000000-0000-4000-8000-000000000003","role":"authenticated","email":"membership-platform-admin-diagnostic@maaref.invalid"}',
  true
);

update public.memberships
set member_role = 'owner'
where id = 'a3000000-0000-4000-8000-000000000002';

do $trusted_path$
declare
  v_role text;
begin
  select member_role into v_role
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000002';
  if v_role <> 'owner' then
    raise exception 'TEST_FAILURE: trusted platform-admin role change was blocked';
  end if;
  raise notice 'PASS: trusted platform-admin role change remains available';
end;
$trusted_path$;

rollback;
