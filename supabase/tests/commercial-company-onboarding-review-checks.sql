-- Admin-only onboarding request review lifecycle checks.
-- Run only after the complete commercial schema is replayed in disposable PostgreSQL.
begin;

insert into auth.users (
  id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) values
('d5000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','review-owner@maaref.invalid','',now(),'{}','{}',now(),now()),
('d5000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','review-customer@maaref.invalid','',now(),'{}','{}',now(),now())
on conflict(id) do nothing;

insert into public.platform_admins(user_id,note)
values('d5000000-0000-4000-8000-000000000001','Disposable onboarding review test')
on conflict(user_id) do nothing;

select set_config('request.jwt.claim.sub','d5000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"d5000000-0000-4000-8000-000000000001","role":"authenticated","email":"review-owner@maaref.invalid"}',true);

do $test$
declare
  v_request_id uuid;
  v_result jsonb;
  v_count integer;
begin
  v_request_id := public.commercial_owner_save_company_onboarding_draft(
    p_display_name=>'شركة اختبار دورة المراجعة',
    p_owner_email=>'review-customer@maaref.invalid',
    p_source_type=>'direct',
    p_request_details=>'{"activity_code":"restaurants","branch_limit":1,"user_limit":5}'::jsonb
  );

  v_result := public.commercial_owner_update_company_onboarding_status(v_request_id,'submitted');
  if v_result->>'status' <> 'submitted' then
    raise exception 'TEST_FAILURE: draft did not transition to submitted';
  end if;

  v_result := public.commercial_owner_update_company_onboarding_status(v_request_id,'reviewing');
  if v_result->>'status' <> 'reviewing' then
    raise exception 'TEST_FAILURE: submitted request did not transition to reviewing';
  end if;

  begin
    perform public.commercial_owner_update_company_onboarding_status(v_request_id,'approved');
    raise exception 'TEST_FAILURE: review RPC must not approve/provision a company';
  exception when sqlstate '22023' then
    null;
  end;

  select count(*) into v_count
  from jsonb_array_elements(public.commercial_owner_list_company_onboarding_drafts()) r
  where r->>'request_id'=v_request_id::text and r->>'status'='reviewing';
  if v_count <> 1 then
    raise exception 'TEST_FAILURE: owner request list must include reviewing requests';
  end if;

  v_result := public.commercial_owner_update_company_onboarding_status(v_request_id,'rejected');
  if v_result->>'status' <> 'rejected' then
    raise exception 'TEST_FAILURE: reviewing request did not transition to rejected';
  end if;

  begin
    perform public.commercial_owner_update_company_onboarding_status(v_request_id,'reviewing');
    raise exception 'TEST_FAILURE: terminal rejected request was reopened';
  exception when sqlstate '22023' then
    null;
  end;

  if exists(select 1 from commercial.business_tenants where contact_email='review-customer@maaref.invalid')
     or exists(select 1 from commercial.tenant_licenses l join commercial.business_tenants t on t.id=l.tenant_id where t.contact_email='review-customer@maaref.invalid') then
    raise exception 'TEST_FAILURE: review workflow must not create a tenant or license';
  end if;
end
$test$;

select set_config('request.jwt.claim.sub','d5000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"d5000000-0000-4000-8000-000000000002","role":"authenticated","email":"review-customer@maaref.invalid"}',true);

do $non_owner$
begin
  begin
    perform public.commercial_owner_update_company_onboarding_status(
      (select id from commercial.company_onboarding_requests where display_name='شركة اختبار دورة المراجعة'),
      'cancelled'
    );
    raise exception 'TEST_FAILURE: non-owner updated onboarding request status';
  exception when insufficient_privilege then
    null;
  end;
end
$non_owner$;

rollback;
