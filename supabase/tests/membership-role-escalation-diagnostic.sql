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
),
(
  'a1000000-0000-4000-8000-000000000005',
  '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'membership-other-org-owner-diagnostic@maaref.invalid',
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

insert into public.organizations (id, name, account_type, created_by)
values (
  'a2000000-0000-4000-8000-000000000002',
  'Second disposable organization',
  'company',
  'a1000000-0000-4000-8000-000000000005'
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
),
(
  'a3000000-0000-4000-8000-000000000004',
  'a2000000-0000-4000-8000-000000000002',
  'a1000000-0000-4000-8000-000000000005',
  'owner'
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



-- Baseline authorization catalog assertions required before Marsool can depend
-- on the platform owner, staff, organization, or membership authorization layer.
do $marsool_auth_baseline$
declare
  v_oid oid;
  v_def text;
begin
  if to_regclass('public.platform_admins') is null then
    raise exception 'TEST_FAILURE: canonical platform_admins table is missing';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.platform_admins'::regclass) then
    raise exception 'TEST_FAILURE: platform_admins RLS is not enabled';
  end if;
  if exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='platform_admins'
  ) then
    raise exception 'TEST_FAILURE: platform_admins unexpectedly has a client-facing policy';
  end if;
  -- Inspect explicit ACL entries for API roles, not has_table_privilege():
  -- the latter also reports privileges inherited through PUBLIC/default grants.
  -- RLS with no client policy remains the effective row-access boundary.
  if exists (
    select 1
    from pg_class c
    cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) acl
    where c.oid = 'public.platform_admins'::regclass
      and acl.grantee in (
        (select oid from pg_roles where rolname = 'anon'),
        (select oid from pg_roles where rolname = 'authenticated')
      )
      and acl.privilege_type in ('SELECT','INSERT','UPDATE','DELETE')
  ) then
    raise exception 'TEST_FAILURE: platform_admins has explicit API-role ACL grants';
  end if;
  if not exists (
    select 1 from pg_attribute
    where attrelid='public.platform_admins'::regclass
      and attname='user_id' and atttypid='uuid'::regtype and attnotnull and not attisdropped
  ) or not exists (
    select 1 from pg_attribute
    where attrelid='public.platform_admins'::regclass
      and attname='granted_at' and atttypid='timestamptz'::regtype
      and attnotnull and not attisdropped
  ) or not exists (
    select 1 from pg_attribute
    where attrelid='public.platform_admins'::regclass
      and attname='note' and atttypid='text'::regtype
      and not attnotnull and not attisdropped
  ) then
    raise exception 'TEST_FAILURE: platform_admins canonical column shape drifted';
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.platform_admins'::regclass and contype='p'
      and pg_get_constraintdef(oid)='PRIMARY KEY (user_id)'
  ) or not exists (
    select 1 from pg_constraint
    where conrelid='public.platform_admins'::regclass and contype='f'
      and pg_get_constraintdef(oid) like 'FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE%'
  ) then
    raise exception 'TEST_FAILURE: platform_admins key or auth-user cascade differs from canonical source';
  end if;

  if to_regprocedure('private.is_platform_admin()') is null
     or to_regprocedure('private.has_platform_permission(text)') is null then
    raise exception 'TEST_FAILURE: private owner/staff authorization helper is missing';
  end if;
  select p.oid into v_oid
  from pg_proc p where p.oid='private.is_platform_admin()'::regprocedure;
  if not (select prosecdef from pg_proc where oid=v_oid)
     or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=v_oid),false) then
    raise exception 'TEST_FAILURE: private.is_platform_admin must be SECURITY DEFINER with empty search_path';
  end if;
  select p.oid into v_oid
  from pg_proc p where p.oid='private.has_platform_permission(text)'::regprocedure;
  if not (select prosecdef from pg_proc where oid=v_oid)
     or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=v_oid),false) then
    raise exception 'TEST_FAILURE: private.has_platform_permission must be SECURITY DEFINER with empty search_path';
  end if;
  if to_regprocedure('public.admin_check_platform_permission(text)') is not null then
    select pg_get_functiondef('public.admin_check_platform_permission(text)'::regprocedure) into v_def;
    if (select prosecdef from pg_proc where oid='public.admin_check_platform_permission(text)'::regprocedure) then
      raise exception 'TEST_FAILURE: public permission probe must remain SECURITY INVOKER';
    end if;
    if position('private.has_platform_permission' in v_def)=0 then
      raise exception 'TEST_FAILURE: public permission probe does not delegate to the private helper';
    end if;
  end if;

  if not (select relrowsecurity from pg_class where oid='public.organizations'::regclass)
     or not (select relrowsecurity from pg_class where oid='public.memberships'::regclass) then
    raise exception 'TEST_FAILURE: organization or membership RLS is disabled';
  end if;
  if not exists (
    select 1 from pg_policies where schemaname='public'
      and tablename='organizations' and policyname='organization_select_members'
      and cmd='SELECT'
  ) or not exists (
    select 1 from pg_policies where schemaname='public'
      and tablename='organizations' and policyname='organization_insert_creator'
      and cmd='INSERT'
  ) or not exists (
    select 1 from pg_policies where schemaname='public'
      and tablename='organizations' and policyname='organization_update_admins'
      and cmd='UPDATE'
  ) then
    raise exception 'TEST_FAILURE: expected organization member/creator/admin policies are missing';
  end if;
  if not exists (
    select 1 from pg_policies where schemaname='public'
      and tablename='memberships' and policyname='membership_select_team'
      and cmd='SELECT'
  ) or not exists (
    select 1 from pg_policies where schemaname='public'
      and tablename='memberships' and policyname='membership_insert_owner'
      and cmd='INSERT'
  ) or not exists (
    select 1 from pg_policies where schemaname='public'
      and tablename='memberships' and policyname='membership_update_admins'
      and cmd='UPDATE'
  ) then
    raise exception 'TEST_FAILURE: expected membership self/team/owner policies are missing';
  end if;
  if exists (
    select 1 from pg_policies where schemaname='public'
      and tablename in ('organizations','memberships') and cmd='DELETE'
  ) then
    raise exception 'TEST_FAILURE: unexpected direct DELETE policy on organizations or memberships';
  end if;
  if not exists (
    select 1 from pg_trigger
    where tgrelid='public.memberships'::regclass
      and tgname='guard_membership_role_identity_updates'
      and not tgisinternal
  ) then
    raise exception 'TEST_FAILURE: membership role/identity update guard trigger is missing from branch replay';
  end if;
  if has_table_privilege('authenticated','public.platform_admin_audit_log','INSERT')
     or has_table_privilege('authenticated','public.platform_admin_audit_log','UPDATE')
     or has_table_privilege('authenticated','public.platform_admin_audit_log','DELETE') then
    raise exception 'TEST_FAILURE: authenticated client can directly mutate platform audit log';
  end if;
  raise notice 'PASS: canonical owner/staff helpers and organization/membership RLS catalog baseline verified';
end;
$marsool_auth_baseline$;


-- Anonymous callers must not enumerate organization memberships even though
-- the historical ACL grants SELECT; RLS must return no rows.
reset role;
set local role anon;
select set_config('request.jwt.claim.role', 'anon', true);
select set_config('request.jwt.claims', '{"role":"anon"}', true);

do $anon_membership_read$
declare
  v_visible bigint;
begin
  select count(*) into v_visible
  from public.memberships
  where id in (
    'a3000000-0000-4000-8000-000000000001',
    'a3000000-0000-4000-8000-000000000002',
    'a3000000-0000-4000-8000-000000000003'
  );
  if v_visible <> 0 then
    raise exception 'TEST_FAILURE: anon can read % organization memberships', v_visible;
  end if;
  raise notice 'PASS: anon cannot read organization memberships';
end;
$anon_membership_read$;

-- The platform owner registry must not be enumerable by anonymous clients.
do $anon_platform_admin_read$
declare
  v_visible bigint;
begin
  begin
    select count(*) into v_visible from public.platform_admins;
    if v_visible <> 0 then
      raise exception 'TEST_FAILURE: anon can enumerate % platform owner rows', v_visible;
    end if;
    raise notice 'PASS: anon cannot enumerate platform owner registry';
  exception when insufficient_privilege then
    raise notice 'PASS: anon has no effective read access to platform owner registry';
  end;
end;
$anon_platform_admin_read$;

-- Authenticated organization administrators are not platform owners.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000002', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config(
  'request.jwt.claims',
  '{"sub":"a1000000-0000-4000-8000-000000000002","role":"authenticated","email":"membership-admin-diagnostic@maaref.invalid"}',
  true
);

do $org_admin_platform_admin_isolation$
declare
  v_visible bigint;
  v_changed bigint;
begin
  begin
    select count(*) into v_visible from public.platform_admins;
    if v_visible <> 0 then
      raise exception 'TEST_FAILURE: organization admin can enumerate % platform owner rows', v_visible;
    end if;
    raise notice 'PASS: organization admin cannot enumerate platform owner registry';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin has no effective read access to platform owner registry';
  end;

  begin
    update public.platform_admins
    set note = 'unauthorized diagnostic mutation'
    where user_id = 'a1000000-0000-4000-8000-000000000004';
    get diagnostics v_changed = row_count;
    if v_changed <> 0 then
      raise exception 'TEST_FAILURE: organization admin changed % platform owner rows', v_changed;
    end if;
    raise notice 'PASS: organization admin cannot mutate platform owner registry';
  exception when insufficient_privilege then
    raise notice 'PASS: organization admin has no effective update access to platform owner registry';
  end;
end;
$org_admin_platform_admin_isolation$;

-- Authenticated owner/admin clients cannot delete membership or organization
-- rows directly; the absence of DELETE policies must remain effective.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config(
  'request.jwt.claims',
  '{"sub":"a1000000-0000-4000-8000-000000000001","role":"authenticated","email":"membership-owner-diagnostic@maaref.invalid"}',
  true
);

do $direct_delete_denied$
declare
  v_deleted bigint;
  v_exists boolean;
begin
  delete from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000003';
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'TEST_FAILURE: authenticated owner directly deleted % membership rows', v_deleted;
  end if;

  delete from public.organizations
  where id = 'a2000000-0000-4000-8000-000000000001';
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'TEST_FAILURE: authenticated owner directly deleted % organization rows', v_deleted;
  end if;

  select exists (
    select 1 from public.memberships
    where id = 'a3000000-0000-4000-8000-000000000003'
  ) into v_exists;
  if not v_exists then
    raise exception 'TEST_FAILURE: membership disappeared after denied direct DELETE';
  end if;

  select exists (
    select 1 from public.organizations
    where id = 'a2000000-0000-4000-8000-000000000001'
  ) into v_exists;
  if not v_exists then
    raise exception 'TEST_FAILURE: organization disappeared after denied direct DELETE';
  end if;
  raise notice 'PASS: authenticated owner cannot directly DELETE memberships or organizations';
end;
$direct_delete_denied$;


-- A guessed membership UUID from another organization must not reveal data
-- and cannot be modified through the scoped role-management RPC.
do $cross_org_boundary$
declare
  v_visible bigint;
begin
  select count(*) into v_visible
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000004';
  if v_visible <> 0 then
    raise exception 'TEST_FAILURE: organization A owner read a guessed membership from organization B';
  end if;

  begin
    perform public.set_organization_member_role(
      'a3000000-0000-4000-8000-000000000004',
      'staff'
    );
    raise exception 'TEST_FAILURE: organization A owner changed a role in organization B';
  exception when insufficient_privilege then
    raise notice 'PASS: guessed cross-organization membership UUID cannot be managed';
  end;
end;
$cross_org_boundary$;

rollback;
