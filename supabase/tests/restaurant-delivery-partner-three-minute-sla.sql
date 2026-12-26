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

-- Behavioral starvation regression. The shared disposable concurrency fixture
-- supplies one eligible request with two pending delivery partners. More than
-- 500 older delivery requests without a partner dispatch must not hide it.
DO $starvation$
DECLARE
  v_started timestamptz;
  v_deadline timestamptz;
  v_old_count integer;
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
  ) THEN
    INSERT INTO public.service_requests(
      id,organization_id,created_by,request_type,title,details,city,status,is_public,created_at
    )
    SELECT
      md5('sla-starvation-'||g::text)::uuid,
      '92000000-0000-4000-8000-000000000001',
      '91000000-0000-4000-8000-000000000001',
      'delivery',
      'طلب توصيل خارجي: backlog غير قابل للتقدم '||g::text,
      'Older non-actionable request used by the SLA starvation regression.',
      'القاهرة','open',false,
      now()-interval '2 days'+make_interval(secs=>g)
    FROM generate_series(1,501) g
    ON CONFLICT (id) DO NOTHING;

    SELECT count(*) INTO v_old_count
    FROM public.service_requests r
    WHERE r.id IN (
      SELECT md5('sla-starvation-'||g::text)::uuid FROM generate_series(1,501) g
    );
    IF v_old_count<>501 THEN
      RAISE EXCEPTION 'expected 501 old non-actionable requests, found %',v_old_count;
    END IF;

    UPDATE public.restaurant_external_delivery_dispatch
    SET status='pending',turn_started_at=NULL,response_deadline_at=NULL,
        responded_by=NULL,responded_at=NULL,response_notes=NULL
    WHERE delivery_request_id='93000000-0000-4000-8000-000000000001';

    PERFORM private.refresh_restaurant_delivery_partner_sla(NULL);

    SELECT d.turn_started_at,d.response_deadline_at
    INTO v_started,v_deadline
    FROM public.restaurant_external_delivery_dispatch d
    WHERE d.delivery_request_id='93000000-0000-4000-8000-000000000001'
      AND d.delivery_organization_id='92000000-0000-4000-8000-000000000002'
      AND d.status='pending';

    IF v_started IS NULL OR v_deadline IS NULL THEN
      RAISE EXCEPTION 'eligible request after 501 older non-actionable requests was starved';
    END IF;
    IF abs(extract(epoch FROM (v_deadline-v_started))-180)>2 THEN
      RAISE EXCEPTION 'new eligible partner turn must receive a fresh 180-second window';
    END IF;

    DELETE FROM public.service_requests
    WHERE id IN (
      SELECT md5('sla-starvation-'||g::text)::uuid FROM generate_series(1,501) g
    );
  ELSE
    RAISE NOTICE 'SLA starvation behavior skipped: shared disposable delivery fixture is not loaded';
  END IF;
END
$starvation$;
