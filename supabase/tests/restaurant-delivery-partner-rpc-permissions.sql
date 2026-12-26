-- Disposable local PostgreSQL only: restaurant delivery partner RPC ACL contract.
-- The old restaurant preference CRUD RPCs are intentionally revoked by
-- 20261213123500_revoke_unused_legacy_authenticated_rpc_access.sql.
-- Test the supported partner-dispatch APIs instead of incorrectly reopening legacy RPCs.
\\set ON_ERROR_STOP on
DO $test$
DECLARE
  v_name text;
  v_oid oid;
  v_def text;
BEGIN
  FOREACH v_name IN ARRAY ARRAY[
    'list_external_delivery_partner_requests',
    'respond_external_delivery_request',
    'list_restaurant_external_delivery_status',
    'list_external_delivery_partner_requests_sla'
  ] LOOP
    SELECT p.oid INTO v_oid
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname=v_name;

    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'missing supported restaurant delivery partner RPC: %',v_name;
    END IF;
    IF NOT has_function_privilege('authenticated',v_oid,'EXECUTE') THEN
      RAISE EXCEPTION 'authenticated must execute supported partner RPC: %',v_name;
    END IF;
    IF has_function_privilege('anon',v_oid,'EXECUTE') THEN
      RAISE EXCEPTION 'anon must not execute partner RPC: %',v_name;
    END IF;
    IF NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_oid) THEN
      RAISE EXCEPTION 'partner RPC must remain SECURITY DEFINER: %',v_name;
    END IF;
    IF NOT coalesce((SELECT proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_oid),false) THEN
      RAISE EXCEPTION 'partner RPC must pin an empty search_path: %',v_name;
    END IF;
    v_def:=pg_get_functiondef(v_oid);
    IF position('private.has_org_role' in v_def)=0 THEN
      RAISE EXCEPTION 'partner RPC lost organization role guard: %',v_name;
    END IF;
  END LOOP;

  -- Preserve the explicit legacy lockdown; do not re-grant these obsolete APIs.
  FOREACH v_name IN ARRAY ARRAY[
    'list_restaurant_delivery_partners',
    'save_restaurant_delivery_partner',
    'remove_restaurant_delivery_partner'
  ] LOOP
    SELECT p.oid INTO v_oid
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname=v_name;

    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'expected legacy RPC to remain present but revoked: %',v_name;
    END IF;
    IF has_function_privilege('authenticated',v_oid,'EXECUTE')
       OR has_function_privilege('anon',v_oid,'EXECUTE') THEN
      RAISE EXCEPTION 'legacy RPC must remain inaccessible to client roles: %',v_name;
    END IF;
  END LOOP;
END
$test$;
