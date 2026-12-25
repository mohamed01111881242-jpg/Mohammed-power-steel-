-- Disposable migration-chain regression for temporary courier platform-admin RPCs.
DO $test$
DECLARE
  v_signature text;
  v_oid regprocedure;
  v_definition text;
  v_config text[];
  v_public_exec boolean;
BEGIN
  FOREACH v_signature IN ARRAY ARRAY[
    'public.admin_list_temp_courier_bookings()',
    'public.admin_list_temp_courier_incidents()',
    'public.admin_resolve_temp_courier_incident(uuid,text,text)'
  ] LOOP
    v_oid := to_regprocedure(v_signature);
    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'Missing expected RPC: %', v_signature;
    END IF;

    SELECT pg_get_functiondef(p.oid), p.proconfig
      INTO v_definition, v_config
    FROM pg_proc p WHERE p.oid = v_oid;

    IF NOT (SELECT prosecdef FROM pg_proc WHERE oid = v_oid) THEN
      RAISE EXCEPTION 'Expected SECURITY DEFINER: %', v_signature;
    END IF;
    IF NOT coalesce(v_config @> ARRAY['search_path='] OR v_config @> ARRAY['search_path=""'], false) THEN
      RAISE EXCEPTION 'Expected empty fixed search_path: % config=%', v_signature, v_config;
    END IF;
    IF position('private.is_platform_admin()' in v_definition) = 0 THEN
      RAISE EXCEPTION 'Canonical platform-admin helper missing: %', v_signature;
    END IF;
    IF position('mohamed01111881242@gmail.com' in v_definition) > 0 THEN
      RAISE EXCEPTION 'Hard-coded owner email remains in: %', v_signature;
    END IF;
    IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'Anonymous EXECUTE must remain denied: %', v_signature;
    END IF;
    IF NOT has_function_privilege('authenticated', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'Authenticated RPC grant missing: %', v_signature;
    END IF;
    IF NOT has_function_privilege('service_role', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'service_role RPC grant missing: %', v_signature;
    END IF;

    SELECT EXISTS (
      SELECT 1
      FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
    ) INTO v_public_exec
    FROM pg_proc p WHERE p.oid = v_oid;
    IF v_public_exec THEN
      RAISE EXCEPTION 'PUBLIC EXECUTE must remain denied: %', v_signature;
    END IF;
  END LOOP;
END
$test$;
