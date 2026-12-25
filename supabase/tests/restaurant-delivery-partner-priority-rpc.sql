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
