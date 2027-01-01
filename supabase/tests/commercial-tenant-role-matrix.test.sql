\set ON_ERROR_STOP on
-- Runtime authorization checks for the commercial tenant branch RPCs.
-- Run only after a complete migration replay on disposable local Supabase.
begin;

insert into auth.users(id,email,raw_app_meta_data,raw_user_meta_data)
values
 ('10000000-0000-4000-8000-000000000001','role-matrix-owner-a@example.invalid','{}'::jsonb,'{}'::jsonb),
 ('10000000-0000-4000-8000-000000000002','role-matrix-owner-b@example.invalid','{}'::jsonb,'{}'::jsonb);

insert into commercial.business_tenants(id,display_name,source_type,created_by,status)
values
 ('aaaaaaaa-0000-4000-8000-000000000001','Role Matrix Tenant A','direct','10000000-0000-4000-8000-000000000001','active'),
 ('bbbbbbbb-0000-4000-8000-000000000002','Role Matrix Tenant B','direct','10000000-0000-4000-8000-000000000002','active');

insert into commercial.tenant_memberships(tenant_id,user_id,member_role,membership_status,activated_at)
values
 ('aaaaaaaa-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','owner','active',now()),
 ('bbbbbbbb-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','owner','active',now());

insert into commercial.owner_access_policies(scope_type,scope_id,capability_key,is_allowed,updated_by)
values
 ('tenant','aaaaaaaa-0000-4000-8000-000000000001','tenant.manage_restaurants',true,'10000000-0000-4000-8000-000000000001'),
 ('tenant','aaaaaaaa-0000-4000-8000-000000000001','tenant.manage_branches',true,'10000000-0000-4000-8000-000000000001'),
 ('tenant','bbbbbbbb-0000-4000-8000-000000000002','tenant.manage_restaurants',true,'10000000-0000-4000-8000-000000000002');

insert into public.organizations(id,name,account_type,created_by,is_listed,is_verified)
values
 ('cccccccc-0000-4000-8000-000000000003','Role Matrix Brand','restaurant',
  '10000000-0000-4000-8000-000000000001',false,false);

insert into commercial.tenant_organization_links(tenant_id,organization_id,unit_type,status,created_by)
values
 ('aaaaaaaa-0000-4000-8000-000000000001','cccccccc-0000-4000-8000-000000000003',
  'restaurant','active','10000000-0000-4000-8000-000000000001');

-- The delegated owner with both required permissions can read their own branch dashboard.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
do $$
declare v_result jsonb;
begin
  v_result:=public.commercial_tenant_branch_dashboard(
    'aaaaaaaa-0000-4000-8000-000000000001',
    'cccccccc-0000-4000-8000-000000000003'
  );
  if v_result->>'tenant_id'<>'aaaaaaaa-0000-4000-8000-000000000001'
     or v_result->>'brand_organization_id'<>'cccccccc-0000-4000-8000-000000000003' then
    raise exception 'authorized tenant owner received an unexpected branch dashboard';
  end if;

  -- A valid owner in tenant A must not inspect tenant B.
  begin
    perform public.commercial_tenant_branch_dashboard(
      'bbbbbbbb-0000-4000-8000-000000000002',
      'cccccccc-0000-4000-8000-000000000003'
    );
    raise exception 'cross-tenant branch dashboard access unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;

-- A second tenant owner with restaurant permission but without branch permission
-- must be denied both the branch dashboard and branch creation RPC.
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
do $$
begin
  begin
    perform public.commercial_tenant_branch_dashboard(
      'bbbbbbbb-0000-4000-8000-000000000002',
      'cccccccc-0000-4000-8000-000000000003'
    );
    raise exception 'branch dashboard unexpectedly ignored missing tenant.manage_branches';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.commercial_tenant_create_branch(
      'bbbbbbbb-0000-4000-8000-000000000002',
      'cccccccc-0000-4000-8000-000000000003',
      'Unauthorized Branch','Obour','01000000000'
    );
    raise exception 'branch creation unexpectedly ignored missing tenant.manage_branches';
  exception when insufficient_privilege then null;
  end;
end;
$$;

reset role;
rollback;

\echo 'Commercial tenant role-matrix PostgreSQL tests passed.'
