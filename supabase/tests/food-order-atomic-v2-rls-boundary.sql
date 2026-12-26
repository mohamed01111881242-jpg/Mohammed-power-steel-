-- Direct API access checks against the focused RLS/grant boundary fixture.
\set ON_ERROR_STOP on

SET ROLE anon;
DO $anon$
DECLARE v_denied boolean:=false;
BEGIN
 IF has_table_privilege('anon','public.restaurant_menu_items','SELECT') THEN
  RAISE EXCEPTION 'anon unexpectedly has direct menu-table SELECT after license guard';
 END IF;
 BEGIN
  PERFORM count(*) FROM public.restaurant_menu_items;
 EXCEPTION WHEN insufficient_privilege THEN v_denied:=true;
 END;
 IF NOT v_denied THEN RAISE EXCEPTION 'anon direct menu-table read was not denied'; END IF;
 IF has_table_privilege('anon','public.restaurant_order_items','INSERT') THEN
  RAISE EXCEPTION 'anon unexpectedly has direct order-item INSERT grant';
 END IF;
 IF has_table_privilege('anon','public.delivery_handoff_details','INSERT') THEN
  RAISE EXCEPTION 'anon unexpectedly has direct handoff INSERT grant';
 END IF;
END
$anon$;
RESET ROLE;

SET ROLE authenticated;
DO $authenticated$
DECLARE v_denied boolean; v_error_message text;
BEGIN
 PERFORM set_config('request.jwt.claim.sub','70000000-0000-4000-8000-000000000007',false);
 v_denied:=false;
 BEGIN
  INSERT INTO public.service_requests(
   organization_id,created_by,request_type,title,details,targeted_provider_organization_id
  ) VALUES (
   '10000000-0000-4000-8000-000000000001',
   '70000000-0000-4000-8000-000000000007',
   'food_order','Unauthorized direct order','RLS negative test',
   '20000000-0000-4000-8000-000000000001'
  );
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_error_message = MESSAGE_TEXT;
  IF SQLSTATE='42501' OR (SQLSTATE='P0001' AND v_error_message='Not authorized to inspect this organization subscription') THEN
   v_denied:=true;
  ELSE RAISE;
  END IF;
 END;
 IF NOT v_denied THEN RAISE EXCEPTION 'non-member directly inserted a service request'; END IF;

 PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false);
 v_denied:=false;
 BEGIN
  INSERT INTO public.restaurant_order_items(
   request_id,restaurant_organization_id,item_name,quantity,unit_price_egp,line_total_egp
  ) VALUES (
   '60000000-0000-4000-8000-000000000006',
   '20000000-0000-4000-8000-000000000001',
   'Forged direct item',1,1,1
  );
 EXCEPTION WHEN insufficient_privilege THEN v_denied:=true;
 END;
 IF NOT v_denied THEN RAISE EXCEPTION 'customer directly inserted an item without an owned parent request'; END IF;

 IF has_table_privilege('authenticated','public.delivery_handoff_details','INSERT') THEN
  RAISE EXCEPTION 'authenticated unexpectedly has direct handoff INSERT grant';
 END IF;
END
$authenticated$;
RESET ROLE;

DO $acl$
BEGIN
 IF NOT EXISTS(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='delivery_handoff_details' and c.relrowsecurity) THEN
  RAISE EXCEPTION 'handoff table RLS is not enabled';
 END IF;
END
$acl$;

\echo 'Focused direct API RLS boundaries passed'
