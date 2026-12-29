\set ON_ERROR_STOP on

-- Isolated tenant tests for verified restaurant pickup points and quote storage.
INSERT INTO auth.users(id) VALUES
 ('b3000000-0000-4000-8000-000000000001'),
 ('b3000000-0000-4000-8000-000000000002')
ON CONFLICT(id) DO NOTHING;

INSERT INTO public.organizations(id,name,account_type,created_by,is_listed,city)
VALUES
 ('b4000000-0000-4000-8000-000000000001','Pickup Tenant Restaurant A','restaurant','b3000000-0000-4000-8000-000000000001',true,'القاهرة'),
 ('b4000000-0000-4000-8000-000000000002','Pickup Tenant Restaurant B','restaurant','b3000000-0000-4000-8000-000000000002',true,'القاهرة')
ON CONFLICT(id) DO NOTHING;

INSERT INTO public.memberships(organization_id,user_id,member_role) VALUES
 ('b4000000-0000-4000-8000-000000000001','b3000000-0000-4000-8000-000000000001','owner'),
 ('b4000000-0000-4000-8000-000000000002','b3000000-0000-4000-8000-000000000002','owner')
ON CONFLICT DO NOTHING;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','b3000000-0000-4000-8000-000000000001',false);
DO $pickup_a$
DECLARE v_version integer; v_count integer; v_denied boolean:=false;
BEGIN
  v_version:=public.save_restaurant_delivery_pickup_location(
    'b4000000-0000-4000-8000-000000000001','عنوان استلام المطعم - اختبار','القاهرة',30.05,31.25,12
  );
  IF v_version<>1 THEN RAISE EXCEPTION 'Initial pickup location version must be 1'; END IF;
  v_version:=public.save_restaurant_delivery_pickup_location(
    'b4000000-0000-4000-8000-000000000001','عنوان استلام المطعم - تحديث','القاهرة',30.06,31.26,8
  );
  IF v_version<>2 THEN RAISE EXCEPTION 'Pickup location version must increment'; END IF;
  SELECT count(*) INTO v_count FROM public.restaurant_delivery_pickup_locations;
  IF v_count<>1 THEN RAISE EXCEPTION 'Tenant A must see only its pickup point'; END IF;
  BEGIN
    PERFORM public.save_restaurant_delivery_pickup_location(
      'b4000000-0000-4000-8000-000000000002','موقع مطعم آخر','القاهرة',30.05,31.25,10
    );
  EXCEPTION WHEN insufficient_privilege THEN v_denied:=true;
  END;
  IF NOT v_denied THEN RAISE EXCEPTION 'Tenant A modified tenant B pickup point'; END IF;
  v_denied:=false;
  BEGIN
    PERFORM public.save_restaurant_delivery_pickup_location(
      'b4000000-0000-4000-8000-000000000001','عنوان غير دقيق','القاهرة',30.05,31.25,101
    );
  EXCEPTION WHEN invalid_parameter_value THEN v_denied:=true;
  END;
  IF NOT v_denied THEN RAISE EXCEPTION 'GPS accuracy worse than 100m was accepted'; END IF;
END
$pickup_a$;

SELECT set_config('request.jwt.claim.sub','b3000000-0000-4000-8000-000000000002',false);
DO $pickup_b$
DECLARE v_count integer;
BEGIN
  SELECT count(*) INTO v_count FROM public.restaurant_delivery_pickup_locations;
  IF v_count<>0 THEN RAISE EXCEPTION 'Tenant B read tenant A pickup point'; END IF;
END
$pickup_b$;

RESET ROLE;
\echo 'Restaurant pickup point passed: tenant isolation, versioning, and GPS accuracy validation'
