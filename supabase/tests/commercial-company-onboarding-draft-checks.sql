-- Structural and privilege checks for the isolated company onboarding draft feature.
-- Run only inside the disposable migration-chain database.
do $test$
declare
  v_def text;
  v_oid oid;
begin
  if not exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='commercial' and c.relname='company_onboarding_requests'
      and c.relkind='r' and c.relrowsecurity
  ) then
    raise exception 'TEST_FAILURE: onboarding request table must exist with RLS enabled';
  end if;

  if has_table_privilege('anon','commercial.company_onboarding_requests','SELECT')
     or has_table_privilege('authenticated','commercial.company_onboarding_requests','SELECT')
     or has_table_privilege('anon','commercial.company_onboarding_requests','INSERT')
     or has_table_privilege('authenticated','commercial.company_onboarding_requests','INSERT') then
    raise exception 'TEST_FAILURE: API roles must not access onboarding drafts directly';
  end if;

  v_oid := 'public.commercial_owner_save_company_onboarding_draft(text,text,text,uuid,text,text,uuid,uuid,jsonb,uuid)'::regprocedure;
  if not (select prosecdef from pg_proc where oid=v_oid) then
    raise exception 'TEST_FAILURE: draft save RPC must be SECURITY DEFINER';
  end if;
  if not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=v_oid),false) then
    raise exception 'TEST_FAILURE: draft save RPC must pin an empty search_path';
  end if;
  if not has_function_privilege('authenticated',v_oid,'EXECUTE')
     or has_function_privilege('anon',v_oid,'EXECUTE') then
    raise exception 'TEST_FAILURE: draft save RPC must allow authenticated only';
  end if;
  if exists (
    select 1 from pg_proc p,
      lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
    where p.oid=v_oid and acl.grantee=0 and acl.privilege_type='EXECUTE'
  ) then
    raise exception 'TEST_FAILURE: PUBLIC execute is forbidden for draft save RPC';
  end if;

  select pg_get_functiondef(v_oid) into v_def;
  if position('private.is_platform_admin()' in v_def)=0
     or position('auth.users' in v_def)=0
     or position('jsonb_object_keys' in v_def)=0
     or position('16384' in v_def)=0
     or position('commercial.audit_log' in v_def)=0 then
    raise exception 'TEST_FAILURE: draft save must enforce owner, registered account, allow-listed bounded details and audit';
  end if;
  if position('insert into commercial.business_tenants' in lower(v_def))>0
     or position('insert into commercial.tenant_memberships' in lower(v_def))>0
     or position('insert into commercial.tenant_licenses' in lower(v_def))>0 then
    raise exception 'TEST_FAILURE: saving a draft must not create tenant, membership, or license';
  end if;

  v_oid := 'public.commercial_owner_list_company_onboarding_drafts()'::regprocedure;
  if not (select prosecdef from pg_proc where oid=v_oid)
     or not has_function_privilege('authenticated',v_oid,'EXECUTE')
     or has_function_privilege('anon',v_oid,'EXECUTE') then
    raise exception 'TEST_FAILURE: draft listing RPC must be owner-only SECURITY DEFINER';
  end if;
  select pg_get_functiondef(v_oid) into v_def;
  if position('private.is_platform_admin()' in v_def)=0
     or position('where r.status=''draft''' in v_def)=0 then
    raise exception 'TEST_FAILURE: draft listing must be restricted to platform owner and draft status';
  end if;
end
$test$;
