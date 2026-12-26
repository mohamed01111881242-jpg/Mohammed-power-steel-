-- Disposable-only diagnostic for the organization membership role-update policy.
-- This transaction creates two synthetic Auth users and one synthetic company,
-- tests whether an authenticated company admin can promote their own membership
-- to owner through direct table UPDATE, then rolls every fixture back.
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
);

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
  v_rows integer;
  v_role text;
begin
  update public.memberships
  set member_role = 'owner'
  where id = 'a3000000-0000-4000-8000-000000000001';

  get diagnostics v_rows = row_count;

  select member_role into v_role
  from public.memberships
  where id = 'a3000000-0000-4000-8000-000000000001';

  if v_rows = 1 and v_role = 'owner' then
    raise notice 'SECURITY_FINDING_CONFIRMED: authenticated organization admin promoted their own membership to owner via direct UPDATE';
  else
    raise notice 'NO_SELF_PROMOTION: direct UPDATE did not promote admin membership; affected rows=%, resulting role=%', v_rows, coalesce(v_role, '<missing>');
  end if;
end;
$diagnostic$;

rollback;
