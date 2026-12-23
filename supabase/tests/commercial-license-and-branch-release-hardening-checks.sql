-- Structural regression checks for the 2026-12-23 commercial release hardening migrations.
-- Run only after the authoritative commercial migration chain on an isolated database.
do $$
declare
  v_def text;
begin
  if to_regprocedure('public.commercial_tenant_create_branch(uuid,uuid,text,text,text)') is null
     or to_regprocedure('public.commercial_tenant_branch_dashboard(uuid,uuid)') is null then
    raise exception 'tenant branch RPCs are missing';
  end if;

  select pg_get_functiondef('public.commercial_tenant_create_branch(uuid,uuid,text,text,text)'::regprocedure)
    into v_def;
  if position('tenant.manage_restaurants' in v_def)=0
     or position('tenant.manage_branches' in v_def)=0
     or position('for update' in lower(v_def))=0 then
    raise exception 'branch creation must require both delegated permissions and serialize tenant quota checks';
  end if;

  select pg_get_functiondef('public.commercial_tenant_branch_dashboard(uuid,uuid)'::regprocedure)
    into v_def;
  if position('tenant.manage_restaurants' in v_def)=0
     or position('tenant.manage_branches' in v_def)=0 then
    raise exception 'branch dashboard must require both delegated permissions';
  end if;

  if has_function_privilege('anon','public.commercial_tenant_create_branch(uuid,uuid,text,text,text)','EXECUTE')
     or has_function_privilege('anon','public.commercial_tenant_branch_dashboard(uuid,uuid)','EXECUTE') then
    raise exception 'anonymous users must not execute tenant branch management RPCs';
  end if;

  select pg_get_functiondef('public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz)'::regprocedure)
    into v_def;
  if position('private.is_platform_admin()' in v_def)=0
     or position('for update' in lower(v_def))=0
     or position('company must be pending or active before license issuance' in v_def)=0
     or position('pending company can receive only a pending license' in v_def)=0
     or position('contract_snapshot_version' in v_def)=0
     or position('plan_list_price' in v_def)=0
     or position('purchased_price' in v_def)=0
     or position('reseller_product_grants' in v_def)=0
     or position('for share' in lower(v_def))=0
     or position('reseller_grant_id' in v_def)=0
     or position('reseller_id' in v_def)=0
     or position('commercial.audit_log' in v_def)=0 then
    raise exception 'license issuance is missing owner, tenant-state, locking, immutable-term snapshot or audit guards';
  end if;

  if has_function_privilege('anon','public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz)','EXECUTE')
     or exists (
       select 1 from pg_proc p
       cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
       where p.oid='public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz)'::regprocedure
         and a.grantee=0 and a.privilege_type='EXECUTE'
     ) then
    raise exception 'license issuance must not be executable by anon or PUBLIC';
  end if;
end $$;
