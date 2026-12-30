\set ON_ERROR_STOP on

-- Disposable full-schema integration test only. Uses two restaurants, two customers,
-- and separate manager identities. Never run against hosted production.
INSERT INTO auth.users(id) VALUES
 ('a1000000-0000-4000-8000-000000000001'),
 ('a1000000-0000-4000-8000-000000000002'),
 ('a1000000-0000-4000-8000-000000000011'),
 ('a1000000-0000-4000-8000-000000000012')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.organizations(id,name,account_type,created_by,is_listed,city)
VALUES
 ('a2000000-0000-4000-8000-000000000001','Kitchen Isolation Restaurant A','restaurant','a1000000-0000-4000-8000-000000000001',true,'القاهرة'),
 ('a2000000-0000-4000-8000-000000000002','Kitchen Isolation Restaurant B','restaurant','a1000000-0000-4000-8000-000000000002',true,'القاهرة'),
 ('a2000000-0000-4000-8000-000000000011','Kitchen Isolation Customer A','company','a1000000-0000-4000-8000-000000000011',true,'القاهرة'),
 ('a2000000-0000-4000-8000-000000000012','Kitchen Isolation Customer B','company','a1000000-0000-4000-8000-000000000012',true,'القاهرة')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships(organization_id,user_id,member_role)
VALUES
 ('a2000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','owner'),
 ('a2000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000002','owner'),
 ('a2000000-0000-4000-8000-000000000011','a1000000-0000-4000-8000-000000000011','owner'),
 ('a2000000-0000-4000-8000-000000000012','a1000000-0000-4000-8000-000000000012','owner')
ON CONFLICT DO NOTHING;

INSERT INTO public.service_requests(
 id,organization_id,created_by,request_type,title,details,city,status,is_public,targeted_provider_organization_id
) VALUES
 ('a3000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000011','a1000000-0000-4000-8000-000000000011','food_order','Isolation order A','Disposable tenant A order','القاهرة','in_progress',false,'a2000000-0000-4000-8000-000000000001'),
 ('a3000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000012','a1000000-0000-4000-8000-000000000012','food_order','Isolation order B','Disposable tenant B order','القاهرة','in_progress',false,'a2000000-0000-4000-8000-000000000002')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.offers(request_id,provider_organization_id,created_by,price,details,status)
VALUES
 ('a3000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001',120,'Accepted fixture offer A','accepted'),
 ('a3000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000002',140,'Accepted fixture offer B','accepted')
ON CONFLICT (request_id,provider_organization_id) DO UPDATE SET status='accepted';

INSERT INTO public.restaurant_order_items(
 request_id,restaurant_organization_id,item_name,quantity,unit_price_egp,extras_total_egp,line_total_egp
) VALUES
 ('a3000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','Fixture meal A',1,120,0,120),
 ('a3000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000002','Fixture meal B',1,140,0,140)
ON CONFLICT DO NOTHING;

-- Manager A can see exactly A's accepted order, but cannot read or mutate B's order.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',false);
DO $manager_a$
DECLARE v_count integer; v_denied boolean:=false; v_state text;
BEGIN
 SELECT count(*) INTO v_count
 FROM public.list_restaurant_orders('a2000000-0000-4000-8000-000000000001',80);
 IF v_count<>1 THEN RAISE EXCEPTION 'Restaurant A expected exactly one own order, got %',v_count; END IF;

 BEGIN
  PERFORM * FROM public.list_restaurant_orders('a2000000-0000-4000-8000-000000000002',80);
 EXCEPTION WHEN insufficient_privilege THEN v_denied:=true;
 END;
 IF NOT v_denied THEN RAISE EXCEPTION 'Restaurant A unexpectedly listed Restaurant B orders'; END IF;

 v_denied:=false;
 BEGIN
  PERFORM public.update_restaurant_order_stage(
   'a2000000-0000-4000-8000-000000000001',
   'a3000000-0000-4000-8000-000000000002','preparing',25,'cross-tenant attempt'
  );
 EXCEPTION WHEN insufficient_privilege THEN v_denied:=true;
 END;
 IF NOT v_denied THEN RAISE EXCEPTION 'Restaurant A unexpectedly changed Restaurant B order'; END IF;

 v_state:=public.update_restaurant_order_stage(
  'a2000000-0000-4000-8000-000000000001',
  'a3000000-0000-4000-8000-000000000001','preparing',25,'بدأ المطبخ التحضير'
 );
 IF v_state<>'preparing' THEN RAISE EXCEPTION 'Expected preparing, got %',v_state; END IF;

 v_state:=public.update_restaurant_order_stage(
  'a2000000-0000-4000-8000-000000000001',
  'a3000000-0000-4000-8000-000000000001','ready',25,'الطلب جاهز'
 );
 IF v_state<>'ready' THEN RAISE EXCEPTION 'Expected ready, got %',v_state; END IF;

 v_denied:=false;
 BEGIN
  PERFORM public.update_restaurant_order_stage(
   'a2000000-0000-4000-8000-000000000001',
   'a3000000-0000-4000-8000-000000000001','confirmed',25,'rollback attempt'
  );
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
  IF v_state='42501' OR v_state='P0001' THEN v_denied:=true; ELSE RAISE; END IF;
 END;
 IF NOT v_denied THEN RAISE EXCEPTION 'Restaurant order stage unexpectedly moved backwards'; END IF;

 IF NOT EXISTS(
  SELECT 1 FROM public.restaurant_order_operations
  WHERE request_id='a3000000-0000-4000-8000-000000000001'
    AND restaurant_organization_id='a2000000-0000-4000-8000-000000000001'
    AND status='ready' AND prep_minutes=25 AND kitchen_note='الطلب جاهز'
 ) THEN RAISE EXCEPTION 'Restaurant A final kitchen state was not persisted'; END IF;
END
$manager_a$;

-- Authenticated direct reads are still constrained by the table's tenant RLS.
DO $manager_a_rls$
DECLARE v_count integer;
BEGIN
 SELECT count(*) INTO v_count FROM public.restaurant_order_operations;
 IF v_count<>1 THEN RAISE EXCEPTION 'Restaurant A RLS expected one operation row, got %',v_count; END IF;
END
$manager_a_rls$;

-- Customer A sees its own kitchen progress only, including the ready state.
SELECT set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000011',false);
DO $customer_a$
DECLARE v_count integer; v_status text; v_prep integer;
BEGIN
 SELECT count(*),max(restaurant_status),max(prep_minutes)
 INTO v_count,v_status,v_prep
 FROM public.list_customer_food_order_delivery_progress(ARRAY[
  'a3000000-0000-4000-8000-000000000001'::uuid,
  'a3000000-0000-4000-8000-000000000002'::uuid
 ]);
 IF v_count<>1 THEN RAISE EXCEPTION 'Customer A expected only its own order progress, got %',v_count; END IF;
 IF v_status<>'ready' OR v_prep<>25 THEN
  RAISE EXCEPTION 'Customer A expected ready/25 minutes, got %/%',v_status,v_prep;
 END IF;
END
$customer_a$;

-- Restaurant B starts independent and cannot inherit or see A's operation state.
SELECT set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000002',false);
DO $manager_b$
DECLARE v_count integer; v_denied boolean:=false;
BEGIN
 SELECT count(*) INTO v_count
 FROM public.list_restaurant_orders('a2000000-0000-4000-8000-000000000002',80);
 IF v_count<>1 THEN RAISE EXCEPTION 'Restaurant B expected exactly one own order, got %',v_count; END IF;
 SELECT count(*) INTO v_count FROM public.restaurant_order_operations;
 IF v_count<>0 THEN RAISE EXCEPTION 'Restaurant B direct RLS read leaked % foreign operation rows',v_count; END IF;
 BEGIN
  PERFORM public.update_restaurant_order_stage(
   'a2000000-0000-4000-8000-000000000002',
   'a3000000-0000-4000-8000-000000000001','preparing',20,'reverse cross-tenant attempt'
  );
 EXCEPTION WHEN insufficient_privilege THEN v_denied:=true;
 END;
 IF NOT v_denied THEN RAISE EXCEPTION 'Restaurant B unexpectedly changed Restaurant A order'; END IF;
END
$manager_b$;

RESET ROLE;
\echo 'Restaurant kitchen integration passed: tenant isolation, forward-only stages, RLS, and customer progress'
