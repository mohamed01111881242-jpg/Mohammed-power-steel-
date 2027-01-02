-- Read-only post-migration acceptance checks for restaurant partner SLA.
-- Run only against a disposable database after replaying the complete migration chain.
-- This script performs catalog assertions only; it does not modify application data.

DO $audit$
DECLARE
  v_dispatch regclass := to_regclass('public.restaurant_external_delivery_dispatch');
  v_response regprocedure := to_regprocedure('public.respond_external_delivery_request(uuid,uuid,boolean,text)');
  v_private_response regprocedure := to_regprocedure('private.respond_external_delivery_request_without_sla(uuid,uuid,boolean,text)');
  v_refresh regprocedure := to_regprocedure('private.refresh_restaurant_delivery_partner_sla(uuid)');
  v_list regprocedure := to_regprocedure('public.list_external_delivery_partner_requests_sla(uuid)');
  v_definition text;
BEGIN
  IF v_dispatch IS NULL THEN RAISE EXCEPTION 'Missing dispatch table'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='public' AND table_name='restaurant_external_delivery_dispatch'
      AND column_name='turn_started_at' AND data_type='timestamp with time zone'
  ) THEN RAISE EXCEPTION 'Missing turn_started_at'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='public' AND table_name='restaurant_external_delivery_dispatch'
      AND column_name='response_deadline_at' AND data_type='timestamp with time zone'
  ) THEN RAISE EXCEPTION 'Missing response_deadline_at'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid=v_dispatch AND conname='restaurant_external_delivery_dispatch_status_check'
      AND pg_get_constraintdef(oid) LIKE '%expired%'
  ) THEN RAISE EXCEPTION 'Status constraint does not permit expired'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_class WHERE oid=v_dispatch AND relrowsecurity) THEN
    RAISE EXCEPTION 'RLS is not enabled on dispatch table';
  END IF;
  IF v_response IS NULL OR v_private_response IS NULL OR v_refresh IS NULL OR v_list IS NULL THEN
    RAISE EXCEPTION 'One or more SLA RPC/helper functions are missing';
  END IF;
  IF NOT has_function_privilege('authenticated',v_response,'EXECUTE')
     OR has_function_privilege('anon',v_response,'EXECUTE') THEN
    RAISE EXCEPTION 'Public response RPC grants are not least-privilege';
  END IF;
  IF has_function_privilege('authenticated',v_private_response,'EXECUTE')
     OR has_function_privilege('anon',v_private_response,'EXECUTE') THEN
    RAISE EXCEPTION 'Private preserved response implementation is externally executable';
  END IF;
  IF NOT has_function_privilege('service_role',v_refresh,'EXECUTE')
     OR has_function_privilege('authenticated',v_refresh,'EXECUTE')
     OR has_function_privilege('anon',v_refresh,'EXECUTE') THEN
    RAISE EXCEPTION 'SLA refresher grants are not service-role-only';
  END IF;
  IF has_function_privilege('anon',v_list,'EXECUTE')
     OR NOT has_function_privilege('authenticated',v_list,'EXECUTE') THEN
    RAISE EXCEPTION 'SLA listing RPC grants are not as expected';
  END IF;

  SELECT pg_get_functiondef(v_response) INTO v_definition;
  IF position('refresh_restaurant_delivery_partner_sla' in v_definition)=0
     OR position('respond_external_delivery_request_without_sla' in v_definition)=0 THEN
    RAISE EXCEPTION 'Public response RPC is not wired through SLA enforcement';
  END IF;
  SELECT pg_get_functiondef(v_private_response) INTO v_definition;
  IF position('FOR UPDATE' in upper(v_definition))=0 THEN
    RAISE EXCEPTION 'Preserved response implementation lacks row locking';
  END IF;

  IF to_regclass('cron.job') IS NULL OR NOT EXISTS (
    SELECT 1 FROM cron.job
    WHERE jobname='maaref-restaurant-partner-three-minute-sla'
      AND active
      AND schedule='* * * * *'
      AND command='select private.refresh_restaurant_delivery_partner_sla(null);'
  ) THEN
    RAISE EXCEPTION 'Active one-minute three-minute-SLA cron job is missing or misconfigured';
  END IF;
  IF (
    SELECT count(*) FROM cron.job
    WHERE jobname='maaref-restaurant-partner-three-minute-sla'
  ) <> 1 THEN
    RAISE EXCEPTION 'Duplicate restaurant partner SLA cron jobs are registered';
  END IF;
END
$audit$;

-- Concurrency, queue priority, rejection advancement, timeout advancement,
-- intercity coverage, free-courier precedence, and duplicate acceptance require
-- behavioral tests against seeded disposable fixtures; catalog checks alone
-- do not prove those properties.
