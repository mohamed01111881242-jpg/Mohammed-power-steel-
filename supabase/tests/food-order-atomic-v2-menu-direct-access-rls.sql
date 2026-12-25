-- Disposable regression for direct PostgREST access to restaurant menu items.
BEGIN;
-- Public storefront payloads remain served through the license-gated SECURITY DEFINER RPC.
\set ON_ERROR_STOP on

SET ROLE anon;
DO $anon$
DECLARE denied boolean := false;
BEGIN
  IF has_table_privilege('anon','public.restaurant_menu_items','SELECT') THEN
    RAISE EXCEPTION 'anon still has direct SELECT grant on restaurant_menu_items';
  END IF;
  BEGIN
    PERFORM count(*) FROM public.restaurant_menu_items;
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'anon direct menu table read was not denied'; END IF;
END
$anon$;
RESET ROLE;

INSERT INTO public.memberships(organization_id,user_id,member_role) VALUES
('20000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000007','customer'),
('20000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000004','90000000-0000-4000-8000-000000000010','manager'),
('20000000-0000-4000-8000-000000000002','90000000-0000-4000-8000-000000000011','manager'),
('20000000-0000-4000-8000-000000000008','90000000-0000-4000-8000-000000000012','manager'),
('20000000-0000-4000-8000-000000000002','70000000-0000-4000-8000-000000000007','customer'),
('20000000-0000-4000-8000-000000000009','90000000-0000-4000-8000-000000000013','manager');

SET ROLE authenticated;

DO $customer$
DECLARE visible_count integer; denied boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','70000000-0000-4000-8000-000000000007',false);
  SELECT count(*) INTO visible_count FROM public.restaurant_menu_items
  WHERE organization_id='20000000-0000-4000-8000-000000000001';
  IF visible_count <> 1 THEN RAISE EXCEPTION 'licensed customer should see exactly one available menu item; got %',visible_count; END IF;
  SELECT count(*) INTO visible_count FROM public.restaurant_menu_items
  WHERE organization_id='20000000-0000-4000-8000-000000000002';
  IF visible_count <> 0 THEN RAISE EXCEPTION 'customer unexpectedly saw an unlicensed tenant menu item'; END IF;
  BEGIN
    INSERT INTO public.restaurant_menu_items(organization_id,name,price_egp)
    VALUES ('20000000-0000-4000-8000-000000000001','Customer forged item',1);
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'customer unexpectedly wrote a restaurant menu item'; END IF;
END
$customer$;

DO $licensed_owner$
DECLARE visible_count integer;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000002',false);
  SELECT count(*) INTO visible_count FROM public.restaurant_menu_items
  WHERE organization_id='20000000-0000-4000-8000-000000000001';
  IF visible_count <> 2 THEN RAISE EXCEPTION 'licensed owner should see both catalog rows; got %',visible_count; END IF;
  INSERT INTO public.restaurant_menu_items(organization_id,name,price_egp)
  VALUES ('20000000-0000-4000-8000-000000000001','Licensed owner item',12);
END
$licensed_owner$;


DO $employee_no_manage$
DECLARE denied boolean := false;
BEGIN
  -- Restaurant employees may participate in operations but cannot mutate the menu catalog.
  PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000014',false);
  BEGIN
    INSERT INTO public.restaurant_menu_items(organization_id,name,price_egp)
    VALUES ('20000000-0000-4000-8000-000000000001','Employee forged catalog item',1);
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'restaurant employee unexpectedly received menu catalog write access'; END IF;
END
$employee_no_manage$;

DO $licensed_branch$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000012',false);
  INSERT INTO public.restaurant_menu_items(organization_id,name,price_egp)
  VALUES ('20000000-0000-4000-8000-000000000008','Licensed branch item',15);
END
$licensed_branch$;

DO $expired_tenant$
DECLARE visible_count integer; denied boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000010',false);
  SELECT count(*) INTO visible_count FROM public.restaurant_menu_items
  WHERE organization_id='20000000-0000-4000-8000-000000000004';
  IF visible_count <> 0 THEN RAISE EXCEPTION 'expired tenant unexpectedly read menu rows'; END IF;
  BEGIN
    INSERT INTO public.restaurant_menu_items(organization_id,name,price_egp)
    VALUES ('20000000-0000-4000-8000-000000000004','Expired tenant forged item',1);
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'expired tenant unexpectedly wrote menu row'; END IF;
END
$expired_tenant$;

DO $unlicensed_tenant$
DECLARE visible_count integer; denied boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000011',false);
  SELECT count(*) INTO visible_count FROM public.restaurant_menu_items
  WHERE organization_id='20000000-0000-4000-8000-000000000002';
  IF visible_count <> 0 THEN RAISE EXCEPTION 'unlicensed tenant unexpectedly read menu rows'; END IF;
  BEGIN
    INSERT INTO public.restaurant_menu_items(organization_id,name,price_egp)
    VALUES ('20000000-0000-4000-8000-000000000002','Unlicensed tenant forged item',1);
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'unlicensed tenant unexpectedly wrote menu row'; END IF;
END
$unlicensed_tenant$;

DO $cross_tenant$
DECLARE denied boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000002',false);
  BEGIN
    INSERT INTO public.restaurant_menu_items(organization_id,name,price_egp)
    VALUES ('20000000-0000-4000-8000-000000000004','Cross-tenant forged item',1);
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'licensed owner wrote into another tenant menu'; END IF;
END
$cross_tenant$;

DO $missing_pilot$
DECLARE visible_count integer; denied boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000013',false);
  SELECT count(*) INTO visible_count FROM public.restaurant_menu_items
  WHERE organization_id='20000000-0000-4000-8000-000000000009';
  IF visible_count <> 0 THEN RAISE EXCEPTION 'tenant without digital-menu pilot permission unexpectedly read menu rows'; END IF;
  BEGIN
    INSERT INTO public.restaurant_menu_items(organization_id,name,price_egp)
    VALUES ('20000000-0000-4000-8000-000000000009','Missing pilot permission item',1);
  EXCEPTION WHEN insufficient_privilege THEN denied := true;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'tenant without digital-menu pilot permission unexpectedly wrote menu row'; END IF;
END
$missing_pilot$;

RESET ROLE;
ROLLBACK;
\echo 'Direct restaurant menu license and tenant RLS regression passed'
