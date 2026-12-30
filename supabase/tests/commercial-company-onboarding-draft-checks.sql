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


-- Runtime contract: saving/updating a draft is owner-only and has no tenant side effects.
begin;

insert into auth.users (
  id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) values
('d4000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','company-draft-owner@maaref.invalid','',now(),'{}','{}',now(),now()),
('d4000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','company-draft-customer@maaref.invalid','',now(),'{}','{}',now(),now())
on conflict(id) do nothing;

insert into public.platform_admins(user_id,note)
values('d4000000-0000-4000-8000-000000000001','Disposable company onboarding draft test')
on conflict(user_id) do nothing;

select set_config('request.jwt.claim.sub','d4000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"d4000000-0000-4000-8000-000000000001","role":"authenticated","email":"company-draft-owner@maaref.invalid"}',true);

do $runtime$
declare
  v_request_id uuid;
  v_updated_id uuid;
  v_tenants_before bigint;
  v_memberships_before bigint;
  v_licenses_before bigint;
begin
  select count(*) into v_tenants_before from commercial.business_tenants;
  select count(*) into v_memberships_before from commercial.tenant_memberships;
  select count(*) into v_licenses_before from commercial.tenant_licenses;

  v_request_id := public.commercial_owner_save_company_onboarding_draft(
    p_display_name=>'اختبار شركة المسودات',
    p_owner_email=>'company-draft-customer@maaref.invalid',
    p_source_type=>'direct',
    p_request_details=>'{"activity_code":"restaurants","branch_limit":2,"user_limit":10,"primary_color":"#176b4a","requested_features":["menu.qr","orders.manage"]}'::jsonb
  );
  if v_request_id is null or not exists(
    select 1 from commercial.company_onboarding_requests
    where id=v_request_id and status='draft'
      and owner_user_id='d4000000-0000-4000-8000-000000000002'
  ) then
    raise exception 'TEST_FAILURE: draft must be saved for the registered owner account';
  end if;

  v_updated_id := public.commercial_owner_save_company_onboarding_draft(
    p_display_name=>'اختبار شركة المسودات بعد التعديل',
    p_owner_email=>'company-draft-customer@maaref.invalid',
    p_source_type=>'direct',
    p_request_details=>'{"activity_code":"restaurants","branch_limit":3,"user_limit":12}'::jsonb,
    p_request_id=>v_request_id
  );
  if v_updated_id <> v_request_id then
    raise exception 'TEST_FAILURE: editing a draft must preserve its request ID';
  end if;

  if (select display_name from commercial.company_onboarding_requests where id=v_request_id)
     <> 'اختبار شركة المسودات بعد التعديل' then
    raise exception 'TEST_FAILURE: draft update did not persist';
  end if;
  if (select count(*) from commercial.business_tenants) <> v_tenants_before
     or (select count(*) from commercial.tenant_memberships) <> v_memberships_before
     or (select count(*) from commercial.tenant_licenses) <> v_licenses_before then
    raise exception 'TEST_FAILURE: draft save created a tenant, membership, or license';
  end if;

  begin
    perform public.commercial_owner_save_company_onboarding_draft(
      p_display_name=>'اختبار مفتاح غير مسموح',
      p_owner_email=>'company-draft-customer@maaref.invalid',
      p_source_type=>'direct',
      p_request_details=>'{"tax_number":"must-not-be-stored"}'::jsonb
    );
    raise exception 'TEST_FAILURE: unknown/sensitive draft field was accepted';
  exception when sqlstate '22023' then
    null;
  end;

  perform set_config('request.jwt.claim.sub','d4000000-0000-4000-8000-000000000002',true);
  perform set_config('request.jwt.claims','{"sub":"d4000000-0000-4000-8000-000000000002","role":"authenticated","email":"company-draft-customer@maaref.invalid"}',true);
  begin
    perform public.commercial_owner_save_company_onboarding_draft(
      p_display_name=>'محاولة غير مالك',
      p_owner_email=>'company-draft-customer@maaref.invalid',
      p_source_type=>'direct',
      p_request_details=>'{}'::jsonb
    );
    raise exception 'TEST_FAILURE: non-owner was able to save a company draft';
  exception when insufficient_privilege then
    null;
  end;
end
$runtime$;

rollback;
