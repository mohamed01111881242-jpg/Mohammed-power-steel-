\set ON_ERROR_STOP on
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);

-- Happy path: one parent, one item snapshot, one handoff and one idempotency row.
select public.create_food_order_atomic_v2(
 '10000000-0000-4000-8000-000000000001',
 '11111111-1111-4111-8111-111111111111',
 '22222222-2222-4222-8222-222222222222',
 'اختبار v2','القاهرة',
 '[{"menu_item_id":"55555555-5555-4555-8555-555555555555","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"75.00","addons":[{"name":"جبنة إضافية","price":"10.00"}]}]'::jsonb,
 'عميل اختبار','01000000000','شارع الاختبار 1',30.0444,31.2357,'القاهرة'
) as first_request_id;

do $$
declare v_id uuid;
begin
 select request_id into v_id from public.food_order_submission_keys_v2
 where submission_key='10000000-0000-4000-8000-000000000001';
 if v_id is null
 or (select count(*) from public.restaurant_order_items where request_id=v_id)<>1
 or (select count(*) from public.delivery_handoff_details where request_id=v_id)<>1 then
  raise exception 'happy path failed';
 end if;
 raise notice 'PASS: parent + item snapshot + handoff';
end $$;

-- Same key + same payload returns exactly the original request.
do $$
declare v_first uuid; v_retry uuid;
begin
 select request_id into v_first from public.food_order_submission_keys_v2
 where submission_key='10000000-0000-4000-8000-000000000001';
 v_retry:=public.create_food_order_atomic_v2(
  '10000000-0000-4000-8000-000000000001',
  '11111111-1111-4111-8111-111111111111',
  '22222222-2222-4222-8222-222222222222',
  'اختبار v2','القاهرة',
  '[{"menu_item_id":"55555555-5555-4555-8555-555555555555","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"75.00","addons":[{"name":"جبنة إضافية","price":"10.00"}]}]'::jsonb,
  'عميل اختبار','01000000000','شارع الاختبار 1',30.0444,31.2357,'القاهرة'
 );
 if v_retry is distinct from v_first then raise exception 'same payload retry did not return original id'; end if;
 raise notice 'PASS: same key + same payload returns original request';
end $$;

-- Same key + changed cart must raise conflict.
do $$
declare v_rejected boolean:=false;
begin
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000001',
   '11111111-1111-4111-8111-111111111111',
   '22222222-2222-4222-8222-222222222222',
   'اختبار v2','القاهرة',
   '[{"menu_item_id":"55555555-5555-4555-8555-555555555555","quantity":2,"variant_name":"السعر الأساسي","expected_unit_price":"75.00","addons":[{"name":"جبنة إضافية","price":"10.00"}]}]'::jsonb,
   'عميل اختبار','01000000000','شارع الاختبار 1',30.0444,31.2357,'القاهرة'
  );
 exception when sqlstate '22023' then v_rejected:=true;
 end;
 if not v_rejected then raise exception 'same-key changed payload was not rejected'; end if;
 raise notice 'PASS: same key + changed payload raises conflict';
end $$;

-- Branch resolution: selected branch inherits the active tenant through its brand link.
select public.create_food_order_atomic_v2(
 '10000000-0000-4000-8000-000000000002',
 '11111111-1111-4111-8111-111111111111',
 '33333333-3333-4333-8333-333333333333',
 'طلب فرع','القاهرة',
 '[{"menu_item_id":"66666666-6666-4666-8666-666666666666","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"80.00","addons":[]}]'::jsonb,
 'عميل اختبار','01000000000','شارع الفرع 2',30.05,31.24,'القاهرة'
);

-- Restaurant with no tenant mapping is denied.
do $$
declare v_rejected boolean:=false;
begin
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000003',
   '11111111-1111-4111-8111-111111111111',
   '44444444-4444-4444-8444-444444444444',
   'مطعم بلا ربط','القاهرة',
   '[{"menu_item_id":"77777777-7777-4777-8777-777777777777","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"90.00","addons":[]}]'::jsonb,
   'عميل اختبار','01000000000','شارع الاختبار 3',30.04,31.23,'القاهرة'
  );
 exception when insufficient_privilege then v_rejected:=true;
 end;
 if not v_rejected then raise exception 'unmapped restaurant was not denied'; end if;
 raise notice 'PASS: unmapped restaurant denied';
end $$;

-- Product still in development is ineligible, even with an active-looking license.
do $$
declare v_rejected boolean:=false;
begin
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000004',
   '11111111-1111-4111-8111-111111111111',
   'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',
   'تجربة lifecycle','القاهرة',
   '[{"menu_item_id":"ffffffff-ffff-4fff-8fff-ffffffffffff","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"95.00","addons":[]}]'::jsonb,
   'عميل اختبار','01000000000','شارع الاختبار 4',30.04,31.23,'القاهرة'
  );
 exception when insufficient_privilege then v_rejected:=true;
 end;
 if not v_rejected then raise exception 'in-development product was not denied'; end if;
 raise notice 'PASS: in-development product denied';
end $$;

-- Item insert failure rolls back parent + key + handoff together.
do $$
declare v_before integer; v_rejected boolean:=false;
begin
 select count(*) into v_before from public.service_requests;
 perform set_config('test.fail_item_insert','on',false);
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000005',
   '11111111-1111-4111-8111-111111111111',
   '22222222-2222-4222-8222-222222222222',
   'rollback','القاهرة',
   '[{"menu_item_id":"55555555-5555-4555-8555-555555555555","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"75.00","addons":[]}]'::jsonb,
   'عميل اختبار','01000000000','شارع الاختبار 5',30.04,31.23,'القاهرة'
  );
 exception when others then v_rejected:=true;
 end;
 perform set_config('test.fail_item_insert','off',false);
 if not v_rejected then raise exception 'injected item failure did not abort'; end if;
 if (select count(*) from public.service_requests)<>v_before
 or exists(select 1 from public.food_order_submission_keys_v2 where submission_key='10000000-0000-4000-8000-000000000005') then
  raise exception 'rollback left partial rows';
 end if;
 raise notice 'PASS: injected item failure rolls back parent and idempotency key';
end $$;

-- Stale menu price must be rejected without leaving an order.
do $$
declare v_before integer; v_rejected boolean:=false;
begin
 select count(*) into v_before from public.service_requests;
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000006',
   '11111111-1111-4111-8111-111111111111',
   '22222222-2222-4222-8222-222222222222',
   'سعر قديم','القاهرة',
   '[{"menu_item_id":"55555555-5555-4555-8555-555555555555","quantity":1,"variant_name":"السعر الأساسي","expected_unit_price":"1.00","addons":[]}]'::jsonb,
   'عميل اختبار','01000000000','شارع الاختبار 6',30.04,31.23,'القاهرة'
  );
 exception when others then v_rejected:=true;
 end;
 if not v_rejected or (select count(*) from public.service_requests)<>v_before then
  raise exception 'stale price rejection failed or left partial parent';
 end if;
 raise notice 'PASS: stale price rejected with no parent row';
end $$;

select 'PASS atomic v2 proposal replay: all assertions completed on disposable PostgreSQL' as result;
