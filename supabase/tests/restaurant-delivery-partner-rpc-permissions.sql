-- Disposable local PostgreSQL only: restaurant delivery partner RPC ACL contract.
\set ON_ERROR_STOP on
DO $test$
DECLARE
  v_name text;
  v_oid oid;
  v_def text;
BEGIN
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
      RAISE EXCEPTION 'missing restaurant delivery partner RPC: %',v_name;
    END IF;
    IF NOT has_function_privilege('authenticated',v_oid,'EXECUTE') THEN
      RAISE EXCEPTION 'authenticated must execute restaurant manager RPC: %',v_name;
    END IF;
    IF has_function_privilege('anon',v_oid,'EXECUTE') THEN
      RAISE EXCEPTION 'anon must not execute restaurant manager RPC: %',v_name;
    END IF;
    IF NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_oid) THEN
      RAISE EXCEPTION 'RPC must remain SECURITY DEFINER: %',v_name;
    END IF;
    IF NOT coalesce((SELECT proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_oid),false) THEN
      RAISE EXCEPTION 'RPC must pin an empty search_path: %',v_name;
    END IF;
    v_def:=pg_get_functiondef(v_oid);
    IF position('private.has_org_role' in v_def)=0 THEN
      RAISE EXCEPTION 'RPC lost organization role guard: %',v_name;
    END IF;
  END LOOP;

  SELECT p.oid INTO v_oid
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname='save_restaurant_delivery_partner';
  v_def:=pg_get_functiondef(v_oid);
  IF position('account_type' in v_def)=0 OR position('delivery_company' in v_def)=0 THEN
    RAISE EXCEPTION 'save RPC must validate restaurant and delivery-company organization types';
  END IF;
END
$test$;
