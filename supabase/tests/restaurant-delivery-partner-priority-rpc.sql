-- Disposable local PostgreSQL only: authoritative partner queue acceptance guard.
\set ON_ERROR_STOP on
DO $test$
DECLARE
 v_oid oid;
 v_def text;
BEGIN
 SELECT p.oid INTO v_oid
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='respond_external_delivery_request'
  AND pg_get_function_identity_arguments(p.oid)='p_delivery_request_id uuid, p_organization_id uuid, p_accept boolean, p_response_notes text';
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
 v_def:=pg_get_functiondef(v_oid);
 IF position('waiting_turn' in v_def)=0
  OR position('earlier.partner_priority' in v_def)=0
  OR position('delivery_coverage_areas' in v_def)=0
  OR position('FOR UPDATE' in upper(v_def))=0 THEN
  RAISE EXCEPTION 'response RPC missing authoritative priority, coverage, or serialization guard';
 END IF;
 IF position('private.dispatch_ready_restaurant_food_order' in v_def)=0
  OR position('free_courier_priority' in v_def)=0 THEN
  RAISE EXCEPTION 'response RPC lost free-courier-first behavior';
 END IF;
END
$test$;
