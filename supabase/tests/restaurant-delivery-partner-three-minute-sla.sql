-- Disposable local PostgreSQL regression: three-minute restaurant partner SLA.
\set ON_ERROR_STOP on
DO $test$
DECLARE
  v_oid oid;
  v_def text;
  v_count integer;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='public' AND table_name='restaurant_external_delivery_dispatch'
      AND column_name='turn_started_at' AND data_type='timestamp with time zone'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='public' AND table_name='restaurant_external_delivery_dispatch'
      AND column_name='response_deadline_at' AND data_type='timestamp with time zone'
  ) THEN
    RAISE EXCEPTION 'partner dispatch SLA timestamps are missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint c
    JOIN pg_class t ON t.oid=c.conrelid
    JOIN pg_namespace n ON n.oid=t.relnamespace
    WHERE n.nspname='public' AND t.relname='restaurant_external_delivery_dispatch'
      AND c.contype='c' AND pg_get_constraintdef(c.oid) LIKE '%expired%'
  ) THEN
    RAISE EXCEPTION 'partner dispatch expired status is not allowed';
  END IF;

  SELECT p.oid INTO v_oid
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='private' AND p.proname='refresh_restaurant_delivery_partner_sla'
    AND p.pronargs=1 AND p.proargtypes='2950'::oidvector;
  IF v_oid IS NULL OR NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_oid) THEN
    RAISE EXCEPTION 'private SLA processor missing or not SECURITY DEFINER';
  END IF;
  IF NOT coalesce((SELECT proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_oid),false) THEN
    RAISE EXCEPTION 'SLA processor must keep an empty search_path';
  END IF;
  IF has_function_privilege('authenticated',v_oid,'EXECUTE')
     OR has_function_privilege('anon',v_oid,'EXECUTE') THEN
    RAISE EXCEPTION 'SLA processor must not be directly executable by API roles';
  END IF;

  SELECT p.oid INTO v_oid
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname='respond_external_delivery_request'
    AND p.pronargs=4 AND p.proargtypes='2950 2950 16 25'::oidvector;
  IF v_oid IS NULL OR NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_oid) THEN
    RAISE EXCEPTION 'public response RPC missing or not SECURITY DEFINER';
  END IF;
  IF NOT has_function_privilege('authenticated',v_oid,'EXECUTE')
     OR has_function_privilege('anon',v_oid,'EXECUTE') THEN
    RAISE EXCEPTION 'public response RPC ACL must remain authenticated-only';
  END IF;
  v_def:=pg_get_functiondef(v_oid);
  IF position('refresh_restaurant_delivery_partner_sla' in v_def)=0
     OR position('response_deadline_at' in v_def)=0
     OR position('waiting_turn' in v_def)=0
     OR position('respond_external_delivery_request_without_sla' in v_def)=0 THEN
    RAISE EXCEPTION 'response RPC does not enforce the active three-minute turn';
  END IF;

  SELECT p.oid INTO v_oid
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname='list_external_delivery_partner_requests_sla'
    AND p.pronargs=1;
  IF v_oid IS NULL OR NOT has_function_privilege('authenticated',v_oid,'EXECUTE')
     OR has_function_privilege('anon',v_oid,'EXECUTE') THEN
    RAISE EXCEPTION 'SLA partner-list RPC missing or has unsafe ACL';
  END IF;
  v_def:=pg_get_functiondef(v_oid);
  IF position('seconds_remaining' in v_def)=0
     OR position('response_deadline_at' in v_def)=0 THEN
    RAISE EXCEPTION 'SLA partner-list RPC does not expose the response timer';
  END IF;

  SELECT count(*) INTO v_count FROM cron.job
  WHERE jobname='maaref-restaurant-partner-three-minute-sla'
    AND command LIKE '%refresh_restaurant_delivery_partner_sla%';
  IF v_count<>1 THEN
    RAISE EXCEPTION 'expected exactly one scheduled partner SLA processor, found %',v_count;
  END IF;
END
$test$;
