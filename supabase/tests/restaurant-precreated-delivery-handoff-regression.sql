\set ON_ERROR_STOP on
-- Full-schema disposable regression: food-order trigger pre-creates the delivery
-- child; restaurant handoff must enrich that exact row and enqueue partner dispatch.
INSERT INTO auth.users(id) VALUES
 ('94000000-0000-4000-8000-000000000001'),
 ('94000000-0000-4000-8000-000000000002')
ON CONFLICT(id) DO NOTHING;

SELECT set_config('request.jwt.claim.sub','94000000-0000-4000-8000-000000000001',false);
INSERT INTO public.organizations(id,name,account_type,created_by,is_listed,city)
VALUES
 ('94100000-0000-4000-8000-000000000001','Handoff Regression Restaurant','restaurant','94000000-0000-4000-8000-000000000001',true,'القاهرة'),
 ('94100000-0000-4000-8000-000000000002','Handoff Regression Delivery','delivery_company','94000000-0000-4000-8000-000000000002',true,'القاهرة'),
 ('94100000-0000-4000-8000-000000000003','Handoff Regression Customer','company','94000000-0000-4000-8000-000000000001',true,'القاهرة')
ON CONFLICT(id) DO NOTHING;

SELECT set_config('request.jwt.claim.sub','',false);
INSERT INTO public.memberships(organization_id,user_id,member_role) VALUES
 ('94100000-0000-4000-8000-000000000001','94000000-0000-4000-8000-000000000001','owner'),
 ('94100000-0000-4000-8000-000000000002','94000000-0000-4000-8000-000000000002','owner')
ON CONFLICT DO NOTHING;

INSERT INTO public.restaurant_delivery_partners(
 restaurant_organization_id,delivery_organization_id,priority,is_active
) VALUES (
 '94100000-0000-4000-8000-000000000001','94100000-0000-4000-8000-000000000002',1,true
) ON CONFLICT DO NOTHING;

INSERT INTO public.service_requests(
 id,organization_id,created_by,request_type,title,details,city,status,is_public,targeted_provider_organization_id
) VALUES (
 '94200000-0000-4000-8000-000000000001',
 '94100000-0000-4000-8000-000000000003',
 '94000000-0000-4000-8000-000000000001',
 'food_order','Regression meal','Disposable pre-created child test',
 'القاهرة','in_progress',false,'94100000-0000-4000-8000-000000000001'
) ON CONFLICT(id) DO NOTHING;

-- Assert that the legacy food-order trigger has already created the child.
DO $preexisting$
BEGIN
 IF NOT EXISTS(
  SELECT 1 FROM public.service_requests
  WHERE parent_request_id='94200000-0000-4000-8000-000000000001' AND request_type='delivery'
 ) THEN RAISE EXCEPTION 'fixture did not pre-create the delivery child'; END IF;
END
$preexisting$;

INSERT INTO public.delivery_handoff_details(
 request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
) VALUES (
 '94200000-0000-4000-8000-000000000001','Regression Customer','01012345678',
 'شارع التسليم 10',30.0500,31.2400,'القاهرة',now()
) ON CONFLICT(request_id) DO UPDATE SET
 contact_name=excluded.contact_name,contact_phone=excluded.contact_phone,
 dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
 dropoff_longitude=excluded.dropoff_longitude,dropoff_city=excluded.dropoff_city,updated_at=now();

INSERT INTO public.offers(request_id,provider_organization_id,created_by,price,details,status)
VALUES (
 '94200000-0000-4000-8000-000000000001','94100000-0000-4000-8000-000000000001',
 '94000000-0000-4000-8000-000000000001',100,'Accepted regression order','accepted'
) ON CONFLICT(request_id,provider_organization_id) DO UPDATE SET status='accepted';

SELECT set_config('request.jwt.claim.sub','94000000-0000-4000-8000-000000000001',false);

-- The client cannot substitute a different city from the persisted customer handoff.
DO $reject_mismatched_dropoff_city$
DECLARE v_rejected boolean:=false;
BEGIN
 BEGIN
  PERFORM public.create_restaurant_food_order_delivery_request(
   '94100000-0000-4000-8000-000000000001',
   '94200000-0000-4000-8000-000000000001',
   'وجبة اختبار','عنوان استلام المطعم',30.0444,31.2357,12.5,
   now()+interval '15 minutes','الجيزة','يجب رفض مدينة مختلفة عن بيانات العميل'
  );
 EXCEPTION WHEN raise_exception THEN
  v_rejected:=true;
 END;
 IF NOT v_rejected THEN
  RAISE EXCEPTION 'mismatched client dropoff city was accepted';
 END IF;
END
$reject_mismatched_dropoff_city$;

CREATE TEMP TABLE handoff_result AS
SELECT public.create_restaurant_food_order_delivery_request(
 '94100000-0000-4000-8000-000000000001',
 '94200000-0000-4000-8000-000000000001',
 'وجبة اختبار','عنوان استلام المطعم',30.0444,31.2357,12.5,
 now()+interval '15 minutes','القاهرة','اختبار تسليم'
) AS delivery_request_id;

DO $assert_first$
DECLARE v_id uuid; v_count integer;
BEGIN
 SELECT delivery_request_id INTO v_id FROM handoff_result;
 IF NOT EXISTS(SELECT 1 FROM public.service_requests WHERE id=v_id
   AND parent_request_id='94200000-0000-4000-8000-000000000001'
   AND organization_id='94100000-0000-4000-8000-000000000001'
   AND title LIKE 'طلب توصيل خارجي:%') THEN
  RAISE EXCEPTION 'pre-created delivery child was not promoted for restaurant dispatch';
 END IF;
 SELECT count(*) INTO v_count FROM public.delivery_request_pickup_locations
  WHERE delivery_request_id=v_id AND pickup_address='عنوان استلام المطعم'
   AND pickup_gps_accuracy_m=12.5;
 IF v_count<>1 THEN RAISE EXCEPTION 'pickup GPS/address was not persisted exactly once'; END IF;
 SELECT count(*) INTO v_count FROM public.delivery_handoff_details
  WHERE request_id=v_id AND dropoff_address='شارع التسليم 10' AND dropoff_city='القاهرة';
 IF v_count<>1 THEN RAISE EXCEPTION 'customer handoff details were not copied to delivery child'; END IF;
 SELECT count(*) INTO v_count FROM public.delivery_route_details
  WHERE delivery_request_id=v_id AND pickup_latitude=30.0444 AND dropoff_latitude=30.0500;
 IF v_count<>1 THEN RAISE EXCEPTION 'delivery route was not persisted exactly once'; END IF;
 SELECT count(*) INTO v_count FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id=v_id AND delivery_organization_id='94100000-0000-4000-8000-000000000002'
   AND status='pending';
 IF v_count<>1 THEN RAISE EXCEPTION 'delivery partner dispatch was not enqueued exactly once'; END IF;
END
$assert_first$;

-- Retry must return the same child and must not duplicate pickup, route or dispatch rows.
CREATE TEMP TABLE handoff_retry AS
SELECT public.create_restaurant_food_order_delivery_request(
 '94100000-0000-4000-8000-000000000001',
 '94200000-0000-4000-8000-000000000001',
 'وجبة اختبار','عنوان استلام المطعم',30.0444,31.2357,12.5,
 now()+interval '15 minutes','القاهرة','اختبار تسليم'
) AS delivery_request_id;

DO $assert_retry$
DECLARE v_first uuid; v_retry uuid; v_id uuid; v_count integer;
BEGIN
 SELECT delivery_request_id INTO v_first FROM handoff_result;
 SELECT delivery_request_id INTO v_retry FROM handoff_retry;
 IF v_first IS DISTINCT FROM v_retry THEN RAISE EXCEPTION 'retry returned a different delivery child'; END IF;
 v_id:=v_first;
 SELECT count(*) INTO v_count FROM public.service_requests
  WHERE parent_request_id='94200000-0000-4000-8000-000000000001' AND request_type='delivery';
 IF v_count<>1 THEN RAISE EXCEPTION 'retry created % delivery children',v_count; END IF;
 SELECT count(*) INTO v_count FROM public.delivery_request_pickup_locations WHERE delivery_request_id=v_id;
 IF v_count<>1 THEN RAISE EXCEPTION 'retry duplicated pickup rows: %',v_count; END IF;
 SELECT count(*) INTO v_count FROM public.delivery_route_details WHERE delivery_request_id=v_id;
 IF v_count<>1 THEN RAISE EXCEPTION 'retry duplicated route rows: %',v_count; END IF;
 SELECT count(*) INTO v_count FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id=v_id AND delivery_organization_id='94100000-0000-4000-8000-000000000002';
 IF v_count<>1 THEN RAISE EXCEPTION 'retry duplicated partner dispatch rows: %',v_count; END IF;
END
$assert_retry$;

\echo 'Restaurant pre-created delivery handoff regression passed: pickup, handoff, route, partner inbox, idempotent retry'
