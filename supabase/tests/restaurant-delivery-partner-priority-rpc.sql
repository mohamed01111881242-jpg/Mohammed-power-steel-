-- Disposable local PostgreSQL only: authoritative partner queue acceptance guard.
\set ON_ERROR_STOP on
DO $test$
DECLARE
 v_oid oid;
 v_private_oid oid;
 v_def text;
 v_private_def text;
BEGIN
 SELECT p.oid INTO v_oid
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='respond_external_delivery_request'
  AND p.pronargs=4 AND p.proargtypes='2950 2950 16 25'::oidvector;
 IF v_oid IS NULL THEN
  RAISE EXCEPTION 'missing canonical respond_external_delivery_request(uuid,uuid,boolean,text)';
 END IF;
 IF NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_oid) THEN
  RAISE EXCEPTION 'response RPC must remain SECURITY DEFINER';
 END IF;
 IF NOT coalesce((SELECT proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_oid),false) THEN
  RAISE EXCEPTION 'response RPC must retain empty search_path';
 END IF;
 IF NOT has_function_privilege('authenticated',v_oid,'EXECUTE')
  OR has_function_privilege('anon',v_oid,'EXECUTE') THEN
  RAISE EXCEPTION 'response RPC ACL must remain authenticated-only';
 END IF;

 -- The public wrapper owns the SLA gate; the renamed private function retains
 -- the pre-existing authoritative partner-priority and courier-dispatch logic.
 v_def:=pg_get_functiondef(v_oid);
 IF position('private.refresh_restaurant_delivery_partner_sla' in v_def)=0
  OR position('waiting_turn' in v_def)=0
  OR position('response_deadline_at' in v_def)=0
  OR position('private.respond_external_delivery_request_without_sla' in v_def)=0 THEN
  RAISE EXCEPTION 'public response wrapper is missing the SLA/deadline gate';
 END IF;

 SELECT p.oid INTO v_private_oid
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='private' AND p.proname='respond_external_delivery_request_without_sla'
  AND p.pronargs=4 AND p.proargtypes='2950 2950 16 25'::oidvector;
 IF v_private_oid IS NULL THEN
  RAISE EXCEPTION 'missing preserved private response implementation';
 END IF;
 IF has_function_privilege('authenticated',v_private_oid,'EXECUTE')
  OR has_function_privilege('anon',v_private_oid,'EXECUTE') THEN
  RAISE EXCEPTION 'private response implementation must not be directly executable by clients';
 END IF;
 v_private_def:=pg_get_functiondef(v_private_oid);
 IF position('waiting_turn' in v_private_def)=0
  OR position('earlier.partner_priority' in v_private_def)=0
  OR position('delivery_coverage_areas' in v_private_def)=0
  OR position('FOR UPDATE' in upper(v_private_def))=0 THEN
  RAISE EXCEPTION 'preserved response implementation missing priority, coverage, or serialization guard';
 END IF;
 IF position('private.dispatch_ready_restaurant_food_order' in v_private_def)=0
  OR position('free_courier_priority' in v_private_def)=0 THEN
  RAISE EXCEPTION 'preserved response implementation lost free-courier-first behavior';
 END IF;
END
$test$;


-- SLA scheduler, authoritative deadline advancement, and inbox RPC contract.
-- These are database-catalog assertions; live multi-session race simulation
-- remains a separate integration-test requirement.
DO $sla_contract$
DECLARE
 v_refresh oid;
 v_refresh_def text;
 v_list oid;
 v_list_def text;
 v_status_check text;
BEGIN
 SELECT p.oid INTO v_refresh
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='private'
   AND p.proname='refresh_restaurant_delivery_partner_sla'
   AND p.pronargs=1 AND p.proargtypes='2950'::oidvector;
 IF v_refresh IS NULL THEN
   RAISE EXCEPTION 'missing private SLA advancement function';
 END IF;
 IF NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_refresh)
   OR NOT coalesce((SELECT proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_refresh),false) THEN
   RAISE EXCEPTION 'SLA advancement must be SECURITY DEFINER with empty search_path';
 END IF;
 IF has_function_privilege('authenticated',v_refresh,'EXECUTE')
   OR has_function_privilege('anon',v_refresh,'EXECUTE')
   OR NOT has_function_privilege('service_role',v_refresh,'EXECUTE') THEN
   RAISE EXCEPTION 'SLA advancement must be service_role-only';
 END IF;
 v_refresh_def:=pg_get_functiondef(v_refresh);
 IF position('FOR UPDATE SKIP LOCKED' in upper(v_refresh_def))=0
   OR position('response_deadline_at' in v_refresh_def)=0
   OR position('interval ''3 minutes''' in v_refresh_def)=0
   OR position('delivery_courier_assignments' in v_refresh_def)=0
   OR position('platform_delivery_assignments' in v_refresh_def)=0
   OR position('delivery_coverage_areas' in v_refresh_def)=0 THEN
   RAISE EXCEPTION 'SLA advancement lost serialization, three-minute window, courier-first, or coverage rules';
 END IF;

 IF NOT EXISTS (
   SELECT 1 FROM cron.job
   WHERE jobname='maaref-restaurant-partner-three-minute-sla'
     AND schedule='15 seconds'
     AND command LIKE '%private.refresh_restaurant_delivery_partner_sla%'
 ) THEN
   RAISE EXCEPTION '15-second SLA advancement cron job is missing';
 END IF;

 SELECT p.oid INTO v_list
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public'
   AND p.proname='list_external_delivery_partner_requests_sla'
   AND p.pronargs=1 AND p.proargtypes='2950'::oidvector;
 IF v_list IS NULL THEN
   RAISE EXCEPTION 'missing SLA-aware delivery partner inbox RPC';
 END IF;
 IF NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_list)
   OR NOT coalesce((SELECT proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_list),false) THEN
   RAISE EXCEPTION 'partner inbox RPC must be SECURITY DEFINER with empty search_path';
 END IF;
 IF NOT has_function_privilege('authenticated',v_list,'EXECUTE')
   OR has_function_privilege('anon',v_list,'EXECUTE') THEN
   RAISE EXCEPTION 'partner inbox RPC must be authenticated-only';
 END IF;
 v_list_def:=pg_get_functiondef(v_list);
 IF position('private.has_org_role' in v_list_def)=0
   OR position('delivery_company' in v_list_def)=0
   OR position('seconds_remaining' in v_list_def)=0
   OR position('dropoff_city' in v_list_def)=0 THEN
   RAISE EXCEPTION 'partner inbox RPC lost role, company, deadline, or intercity coverage checks';
 END IF;

 SELECT pg_get_constraintdef(c.oid) INTO v_status_check
 FROM pg_constraint c
 JOIN pg_class t ON t.oid=c.conrelid
 JOIN pg_namespace n ON n.oid=t.relnamespace
 WHERE n.nspname='public'
   AND t.relname='restaurant_external_delivery_dispatch'
   AND c.conname='restaurant_external_delivery_dispatch_status_check';
 IF v_status_check IS NULL OR position('expired' in v_status_check)=0 THEN
   RAISE EXCEPTION 'dispatch status constraint must include expired';
 END IF;
END
$sla_contract$;


-- The public response wrapper must acquire the delivery parent lock before
-- refreshing SLA state or locking an individual partner dispatch row. This
-- prevents opposite child-row/parent-row lock ordering under concurrent replies.
DO $lock_order$
DECLARE
 v_oid oid;
 v_def text;
 v_parent_lock integer;
 v_sla_refresh integer;
 v_child_lock integer;
BEGIN
 SELECT p.oid INTO v_oid
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public'
   AND p.proname='respond_external_delivery_request'
   AND p.pronargs=4 AND p.proargtypes='2950 2950 16 25'::oidvector;
 IF v_oid IS NULL THEN
   RAISE EXCEPTION 'missing public partner response wrapper';
 END IF;
 v_def:=pg_get_functiondef(v_oid);
 v_parent_lock:=position('FROM public.service_requests r' in v_def);
 v_sla_refresh:=position('private.refresh_restaurant_delivery_partner_sla' in v_def);
 v_child_lock:=position('FROM public.restaurant_external_delivery_dispatch d' in v_def);
 IF v_parent_lock=0 OR v_sla_refresh=0 OR v_child_lock=0
   OR position('FOR UPDATE' in upper(v_def))=0
   OR NOT (v_parent_lock<v_sla_refresh AND v_sla_refresh<v_child_lock) THEN
   RAISE EXCEPTION 'partner response must lock delivery parent before SLA refresh and partner dispatch row';
 END IF;
END
$lock_order$;
