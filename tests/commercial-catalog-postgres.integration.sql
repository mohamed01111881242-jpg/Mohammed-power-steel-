-- Public storefront branding resolver coverage added; rerun isolated suite.
-- Free isolated PostgreSQL integration checks for the commercial tenant/catalog migrations.
-- This test database is ephemeral and is not connected to Supabase production.

do $test$
declare
  v_reseller uuid;
  v_company uuid;
  v_member uuid;
  v_category uuid;
  v_product uuid;
  v_feature uuid;
  v_addon uuid;
  v_catalog jsonb;
  v_challenge jsonb;\n  v_pending_challenge jsonb;\n  v_public_brand jsonb;
  v_domain uuid;
  v_denied boolean;
  v_checks jsonb := jsonb_build_object(
    'end_to_end_tests',true,
    'tenant_isolation_tests',true,
    'role_permission_tests',true,
    'server_side_validation',true,
    'audit_coverage',true,
    'backup_retention_review',true,
    'privacy_legal_review',true,
    'device_notification_map_tests',true,
    'cancellation_collection_rules',true,
    'owner_release_approval',true
  );
begin
  -- Non-owner must not create tenants.
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
  perform set_config('test.platform_admin','false',true);
  v_denied := false;
  begin
    perform public.commercial_admin_create_tenant(
      'blocked-tenant','Blocked tenant','direct_company',
      '00000000-0000-0000-0000-000000000002'
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then raise exception 'FAIL: non-owner created a commercial tenant'; end if;

  -- Platform owner creates reseller and direct-company tenants.
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
  perform set_config('test.platform_admin','true',true);
  v_reseller := public.commercial_admin_create_tenant(
    'qa-reseller','QA Reseller','reseller',
    '00000000-0000-0000-0000-000000000002'
  );
  v_company := public.commercial_admin_create_tenant(
    'qa-company','QA Company','direct_company',
    '00000000-0000-0000-0000-000000000002'
  );

  -- Owner controls collection method and reseller commission.
  perform public.commercial_admin_assign_reseller(v_reseller,v_company,'reseller_collects',500);

  -- Company owner may invite a scoped support agent, but cannot appoint company_admin.
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
  perform set_config('test.platform_admin','false',true);
  v_member := public.commercial_admin_add_existing_member(
    v_company,'00000000-0000-0000-0000-000000000003','support_agent'
  );
  v_denied := false;
  begin
    perform public.commercial_admin_update_member_role(v_company,v_member,'company_admin');
  exception when others then
    v_denied := true;
  end;
  if not v_denied then raise exception 'FAIL: company owner appointed company_admin'; end if;

  -- Another account cannot accept the invitation; the invited account can.
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
  v_denied := false;
  begin
    perform public.commercial_accept_tenant_invitation(v_company,v_member);
  exception when others then
    v_denied := true;
  end;
  if not v_denied then raise exception 'FAIL: a different account accepted the invitation'; end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
  perform public.commercial_accept_tenant_invitation(v_company,v_member);
  if not exists (
    select 1 from public.commercial_tenant_memberships
    where id=v_member and tenant_id=v_company
      and user_id='00000000-0000-0000-0000-000000000003'
      and membership_status='active'
  ) then raise exception 'FAIL: invited user membership did not activate'; end if;

  -- Catalog is readable only through the owner RPC, not direct table grants.
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
  perform set_config('test.platform_admin','true',true);
  v_catalog := public.commercial_owner_get_catalog();
  if jsonb_array_length(v_catalog->'categories') <> 10 then
    raise exception 'FAIL: expected 10 seeded product categories';
  end if;
  if jsonb_array_length(v_catalog->'products') <> 10 then
    raise exception 'FAIL: expected 10 seeded product families';
  end if;
  if jsonb_array_length(v_catalog->'addons') <> 10 then
    raise exception 'FAIL: expected 10 seeded add-ons';
  end if;
  if exists(select 1 from public.commercial_products where lifecycle_status='available') then
    raise exception 'FAIL: seed marked a product available without release approval';
  end if;

  v_category := public.commercial_owner_save_category(
    null,'qa_category','تصنيف اختبار','اختبار آلي',true,999
  );
  v_product := public.commercial_owner_save_product(
    null,v_category,'qa_product','منتج اختبار','وصف مختصر','وصف تفصيلي',
    'in_development',true,true,false,999
  );
  v_feature := public.commercial_owner_save_feature(
    null,v_product,'qa.feature','ميزة اختبار','ميزة تجريبية',true,true,1
  );
  v_addon := public.commercial_owner_save_addon(
    null,'qa_addon','إضافة اختبار','إضافة تجريبية','planned'
  );
  perform public.commercial_owner_link_addon(v_product,v_addon,true,true);

  -- A complete review may release a product; changing its feature revokes that release.
  perform public.commercial_owner_approve_product_release(v_product,v_checks,'Automated isolated test');
  if not exists(select 1 from public.commercial_products
    where id=v_product and lifecycle_status='available'
      and release_approved_at is not null and release_approved_by is not null) then
    raise exception 'FAIL: approved product did not become available';
  end if;
  perform public.commercial_owner_save_feature(
    v_feature,v_product,'qa.feature','ميزة اختبار محدثة','تعديل يوجب إعادة المراجعة',true,true,1
  );
  if not exists(select 1 from public.commercial_products
    where id=v_product and lifecycle_status='in_development'
      and release_approved_at is null and release_approved_by is null) then
    raise exception 'FAIL: feature edit did not revoke prior release approval';
  end if;

  -- Verify client roles have no direct read access to catalog tables.
  if has_table_privilege('authenticated','public.commercial_products','SELECT') then
    raise exception 'FAIL: authenticated role has direct catalog table read privilege';
  end if;
  if not exists(select 1 from pg_class where oid='public.commercial_products'::regclass and relrowsecurity) then
    raise exception 'FAIL: product table RLS is not enabled';
  end if;


  -- Switch to the actual company owner before testing tenant-scoped identity controls.
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('test.platform_admin','false',true);
  -- Company identity is editable only by an active tenant owner/admin.
  perform public.commercial_tenant_identity_save(
    v_company,'QA Trade Name',null,'#123456','#ABCDEF','QA Contact','01000000000',
    '01000000000','qa@example.test','New Obour','https://company.example.test'
  );
  if not exists(select 1 from public.commercial_tenant_branding
    where tenant_id=v_company and trade_name='QA Trade Name' and primary_color='#123456') then
    raise exception 'FAIL: company identity was not saved';
  end if;
  -- Domain request returns a DNS TXT challenge but never marks it verified.
  v_challenge:=public.commercial_tenant_domain_request(v_company,'brand.qa-example.test');
  v_domain:=(v_challenge->>'domain_id')::uuid;
  if v_challenge->>'dns_record_type'<>'TXT' or
     v_challenge->>'dns_record_name'<>'_maaref-verification.brand.qa-example.test' then
    raise exception 'FAIL: invalid DNS challenge instructions';
  end if;
  if not exists(select 1 from public.commercial_tenant_domains
    where id=v_domain and verification_status='pending' and verified_at is null
      and verification_token_hash is not null) then
    raise exception 'FAIL: domain became verified before DNS proof';
  end if;
  perform set_config('request.jwt.claim.role','authenticated',true);
  v_denied:=false;
  begin
    perform public.commercial_tenant_domain_finalize_verified(v_domain);
  exception when others then v_denied:=true;
  end;
  if not v_denied then raise exception 'FAIL: authenticated user bypassed server DNS verification'; end if;
  v_denied:=false;
  begin
    perform public.commercial_tenant_domain_set_primary(v_company,v_domain);
  exception when others then v_denied:=true;
  end;
  if not v_denied then raise exception 'FAIL: unverified domain became primary'; end if;
  perform set_config('request.jwt.claim.role','service_role',true);
  perform public.commercial_tenant_domain_finalize_verified(v_domain);
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform public.commercial_tenant_domain_set_primary(v_company,v_domain);
  if not exists(select 1 from public.commercial_tenant_domains
    where id=v_domain and verification_status='verified' and is_primary) then
    raise exception 'FAIL: server-verified domain could not be made primary';
  end if;

  -- Public storefront resolver exposes only the verified primary brand of active tenants.
  update public.commercial_tenants set lifecycle_status='active',activated_at=now()
    where id=v_company;
  v_public_brand:=public.commercial_public_branding_by_hostname('brand.qa-example.test');
  if v_public_brand is null
     or v_public_brand->>'trade_name'<>'QA Trade Name'
     or v_public_brand->>'primary_color'<>'#123456'
     or v_public_brand->>'logo_url' is not null then
    raise exception 'FAIL: verified primary hostname did not resolve expected public brand';
  end if;
  if v_public_brand ?| array['tenant_id','contact_name','support_phone','contact_whatsapp',
      'support_email','contact_address','billing','membership','subscription'] then
    raise exception 'FAIL: public branding resolver exposed private tenant fields';
  end if;
  v_pending_challenge:=public.commercial_tenant_domain_request(v_company,'pending.qa-example.test');
  if public.commercial_public_branding_by_hostname('pending.qa-example.test') is not null then
    raise exception 'FAIL: pending domain resolved a public brand';
  end if;
  if public.commercial_public_branding_by_hostname('unknown.qa-example.test') is not null then
    raise exception 'FAIL: unknown domain resolved a public brand';
  end if;
  if public.commercial_public_branding_by_hostname('not a hostname') is not null then
    raise exception 'FAIL: invalid hostname resolved a public brand';
  end if;


  if not exists(select 1 from storage.buckets where id='commercial-logos'
    and public=true and file_size_limit=2097152
    and allowed_mime_types @> array['image/png','image/jpeg','image/webp']) then
    raise exception 'FAIL: company logo bucket configuration is incorrect';
  end if;
  if not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects'
    and policyname='commercial logo tenant upload' and roles @> array['authenticated']::name[]) then
    raise exception 'FAIL: tenant-scoped logo upload policy is missing';
  end if;
  if not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects'
    and policyname='commercial logo tenant delete') then
    raise exception 'FAIL: tenant-scoped logo delete policy is missing';
  end if;

  raise notice 'PASS: public hostname-to-brand resolver, public-field allowlist, verified-primary and active-tenant gating, unknown/pending/invalid domain rejection, logo storage policies, company identity, DNS challenge gating, tenant creation authorization, reseller assignment, scoped membership, invitation ownership, catalog seed, owner RPC, release gate, release invalidation, and direct-table access controls.';
end
$test$;
-- CI verification branch: run full ephemeral PostgreSQL suite against release snapshot.
