\set ON_ERROR_STOP on
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);

-- 1) Normal path writes parent, immutable item snapshot and handoff in one function call.
select public.create_food_order_atomic(
 '10000000-0000-4000-8000-000000000001',
 '11111111-1111-4111-8111-111111111111',
 '22222222-2222-4222-8222-222222222222',
 'اختبار طلب ذري','القاهرة',
 '[{"menu_item_id":"44444444-4444-4444-8444-444444444444","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"75.00","addons":[]}]'::jsonb,
 'عميل اختبار','01000000000','شارع الاختبار، عمارة 1',30.0444,31.2357,'القاهرة'
) as first_request_id;

do $test$
declare v_id uuid; v_items integer; v_handoff integer;
begin
 select request_id into v_id from public.food_order_submission_keys
 where submission_key='10000000-0000-4000-8000-000000000001';
 select count(*) into v_items from public.restaurant_order_items where request_id=v_id;
 select count(*) into v_handoff from public.delivery_handoff_details where request_id=v_id;
 if v_id is null or v_items<>1 or v_handoff<>1 then
   raise exception 'atomic happy-path rows are incomplete';
 end if;
 raise notice 'PASS historical candidate happy path: parent + item + handoff';
end
$test$;

-- 2) Reusing the same key with a changed cart incorrectly returns the old request.
do $test$
declare v_first uuid; v_retry uuid; v_items integer;
begin
 select request_id into v_first from public.food_order_submission_keys
 where submission_key='10000000-0000-4000-8000-000000000001';
 v_retry:=public.create_food_order_atomic(
  '10000000-0000-4000-8000-000000000001',
  '11111111-1111-4111-8111-111111111111',
  '22222222-2222-4222-8222-222222222222',
  'سلة مختلفة','القاهرة',
  '[{"menu_item_id":"44444444-4444-4444-8444-444444444444","quantity":2,"variant_name":"السعر الأساسي","expected_unit_price":"75.00","addons":[]}]'::jsonb,
  'اسم مختلف','01111111111','عنوان مختلف',30.05,31.24,'الجيزة'
 );
 select count(*) into v_items from public.restaurant_order_items where request_id=v_first;
 if v_retry<>v_first or v_items<>1 then
   raise exception 'expected historical same-key/different-payload defect was not reproduced';
 end if;
 raise notice 'KNOWN BLOCKER REPRODUCED: same key + changed payload silently returns prior order';
end
$test$;

-- 3) The candidate accepts a listed restaurant that has no tenant link or active license.
do $test$
declare v_id uuid;
begin
 if exists(select 1 from commercial.tenant_organization_links)
    or exists(select 1 from commercial.tenant_licenses)
    or exists(select 1 from commercial.license_entitlements) then
   raise exception 'fixture unexpectedly contains commercial authorization rows';
 end if;
 v_id:=public.create_food_order_atomic(
  '10000000-0000-4000-8000-000000000002',
  '11111111-1111-4111-8111-111111111111',
  '33333333-3333-4333-8333-333333333333',
  'مطعم غير مربوط تجارياً','القاهرة',
  '[{"menu_item_id":"55555555-5555-4555-8555-555555555555","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"120.00","addons":[]}]'::jsonb,
  'عميل اختبار','01000000000','شارع الاختبار، عمارة 2',30.0444,31.2357,'القاهرة'
 );
 if v_id is null then raise exception 'expected missing tenant/license authorization gap was not reproduced'; end if;
 raise notice 'KNOWN BLOCKER REPRODUCED: checkout succeeds without tenant link/license/entitlement';
end
$test$;

-- 4) A server-side item failure must roll back parent, idempotency key and handoff.
do $test$
declare v_before integer; v_after integer;
begin
 select count(*) into v_before from public.service_requests;
 perform set_config('test.fail_item_insert','on',false);
 begin
  perform public.create_food_order_atomic(
   '10000000-0000-4000-8000-000000000003',
   '11111111-1111-4111-8111-111111111111',
   '22222222-2222-4222-8222-222222222222',
   'طلب يجب التراجع عنه','القاهرة',
   '[{"menu_item_id":"44444444-4444-4444-8444-444444444444","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"75.00","addons":[]}]'::jsonb,
   'عميل اختبار','01000000000','شارع الاختبار، عمارة 3',30.0444,31.2357,'القاهرة'
  );
  raise exception 'injected failure did not abort checkout';
 exception when others then
  if sqlerrm='injected failure did not abort checkout' then raise; end if;
 end;
 perform set_config('test.fail_item_insert','off',false);
 select count(*) into v_after from public.service_requests;
 if v_after<>v_before
    or exists(select 1 from public.food_order_submission_keys where submission_key='10000000-0000-4000-8000-000000000003')
    or exists(select 1 from public.delivery_handoff_details where request_id in
       (select id from public.service_requests where title='طلب يجب التراجع عنه')) then
   raise exception 'rollback left partial checkout state';
 end if;
 raise notice 'PASS rollback: failed item insert leaves no parent/key/handoff rows';
end
$test$;

-- 5) Stale expected price is rejected and creates no order.
do $test$
declare v_count integer;
begin
 select count(*) into v_count from public.service_requests;
 begin
  perform public.create_food_order_atomic(
   '10000000-0000-4000-8000-000000000004',
   '11111111-1111-4111-8111-111111111111',
   '22222222-2222-4222-8222-222222222222',
   'سعر غير صحيح','القاهرة',
   '[{"menu_item_id":"44444444-4444-4444-8444-444444444444","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"1.00","addons":[]}]'::jsonb,
   'عميل اختبار','01000000000','شارع الاختبار، عمارة 4',30.0444,31.2357,'القاهرة'
  );
  raise exception 'stale price unexpectedly accepted';
 exception when others then
  if sqlerrm='stale price unexpectedly accepted' then raise; end if;
 end;
 if (select count(*) from public.service_requests)<>v_count then
   raise exception 'stale-price rejection left a parent request';
 end if;
 raise notice 'PASS candidate price mismatch rejection';
end
$test$;

select 'PASS isolated historical replay checks completed; known blockers above remain release blockers' as result;
