#!/usr/bin/env bash
set -euo pipefail
: "${SUPABASE_DB_CONTAINER:=supabase_db_maarefledger}"
PSQL=(docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The disposable Supabase stack runs pg_cron. Pause its 15-second SLA worker
# during this deterministic test so it cannot activate the head partner between
# fixture reset and the explicit refresh assertions below.
"${PSQL[@]}" -c "SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname='maaref-restaurant-partner-three-minute-sla';"
"${PSQL[@]}" -f - < "$SCRIPT_DIR/restaurant-delivery-real-concurrency-fixture.sql"

"${PSQL[@]}" -c "
DO \$sla_runtime\$
DECLARE a record; b record; v_count integer; v_inbox record;
BEGIN
  -- Before the scheduler activates a partner turn, exact pickup/dropoff details
  -- must not be exposed by the authenticated company inbox.
  PERFORM set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',false);
  SELECT * INTO v_inbox
  FROM public.list_external_delivery_partner_requests_sla('92000000-0000-4000-8000-000000000002')
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'active queue head missing from partner inbox before SLA activation';
  END IF;
  IF v_inbox.pickup_address IS NOT NULL OR v_inbox.dropoff_address IS NOT NULL
     OR v_inbox.pickup_latitude IS NOT NULL OR v_inbox.dropoff_latitude IS NOT NULL THEN
    RAISE EXCEPTION 'exact pickup/dropoff location leaked before partner turn activation';
  END IF;

  v_count:=private.refresh_restaurant_delivery_partner_sla('93000000-0000-4000-8000-000000000001');
  SELECT status,turn_started_at,response_deadline_at INTO a
  FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
    AND delivery_organization_id='92000000-0000-4000-8000-000000000002';
  SELECT status,turn_started_at,response_deadline_at INTO b
  FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
    AND delivery_organization_id='92000000-0000-4000-8000-000000000003';

  IF a.status<>'pending' OR a.turn_started_at IS NULL OR a.response_deadline_at IS NULL THEN
    RAISE EXCEPTION 'first eligible partner did not receive an active turn';
  END IF;
  IF abs(extract(epoch FROM (a.response_deadline_at-a.turn_started_at))-180)>2 THEN
    RAISE EXCEPTION 'partner deadline is not three minutes after turn start';
  END IF;
  SELECT * INTO v_inbox
  FROM public.list_external_delivery_partner_requests_sla('92000000-0000-4000-8000-000000000002')
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'active partner inbox row missing after SLA activation';
  END IF;
  IF v_inbox.pickup_address IS NULL OR v_inbox.dropoff_address IS NULL
     OR v_inbox.pickup_latitude IS NULL OR v_inbox.dropoff_latitude IS NULL THEN
    RAISE EXCEPTION 'active partner turn did not receive exact pickup/dropoff details';
  END IF;
  IF b.turn_started_at IS NOT NULL OR b.response_deadline_at IS NOT NULL THEN
    RAISE EXCEPTION 'queued partner clock started before its turn';
  END IF;

  UPDATE public.restaurant_external_delivery_dispatch
  SET response_deadline_at=now()-interval '1 second'
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
    AND delivery_organization_id='92000000-0000-4000-8000-000000000002';
  PERFORM private.refresh_restaurant_delivery_partner_sla('93000000-0000-4000-8000-000000000001');

  SELECT status INTO a FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
    AND delivery_organization_id='92000000-0000-4000-8000-000000000002';
  SELECT status,turn_started_at,response_deadline_at INTO b
  FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
    AND delivery_organization_id='92000000-0000-4000-8000-000000000003';

  IF a.status<>'expired' THEN
    RAISE EXCEPTION 'expired active partner was not transitioned to expired';
  END IF;
  IF b.status<>'pending' OR b.turn_started_at IS NULL OR b.response_deadline_at<=now() THEN
    RAISE EXCEPTION 'next eligible partner did not receive a fresh active deadline';
  END IF;

  PERFORM set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',false);
  SELECT * INTO v_inbox
  FROM public.list_external_delivery_partner_requests_sla('92000000-0000-4000-8000-000000000003')
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001';
  IF NOT FOUND OR v_inbox.pickup_address IS NULL OR v_inbox.dropoff_address IS NULL THEN
    RAISE EXCEPTION 'next partner did not receive exact locations after its own turn began';
  END IF;
END
\$sla_runtime\$;
"
echo "runtime SLA passed: head gets 180 seconds, queued partner waits, expiry advances the queue"
