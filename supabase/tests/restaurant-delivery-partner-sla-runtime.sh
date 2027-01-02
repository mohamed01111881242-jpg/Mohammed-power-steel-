#!/usr/bin/env bash
set -euo pipefail
: "${SUPABASE_DB_CONTAINER:=supabase_db_maarefledger}"
PSQL=(docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"${PSQL[@]}" -f - < "$SCRIPT_DIR/restaurant-delivery-real-concurrency-fixture.sql"

# Pause the disposable three-minute SLA cron worker during deterministic assertions.
# The workflow owns this ephemeral database; no production scheduler is touched.
"${PSQL[@]}" -c "SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname='maaref-restaurant-partner-three-minute-sla';"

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

  -- A waiting partner must not receive an actionable inbox row or exact
  -- customer locations while an earlier eligible partner owns the turn.
  PERFORM set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',false);
  IF EXISTS (
    SELECT 1 FROM public.list_external_delivery_partner_requests_sla('92000000-0000-4000-8000-000000000003')
    WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
  ) THEN
    RAISE EXCEPTION 'waiting partner appeared in the actionable inbox before its turn';
  END IF;
  PERFORM set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',false);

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
  PERFORM set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',false);
  IF EXISTS (
    SELECT 1 FROM public.list_external_delivery_partner_requests_sla('92000000-0000-4000-8000-000000000002')
    WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
  ) THEN
    RAISE EXCEPTION 'expired partner retained an actionable inbox row';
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

# Repeated refreshes must be idempotent: an already active turn keeps its
# original deadline and the queue never gains a second active partner.
"${PSQL[@]}" -c "
DO \$sla_idempotency\$
DECLARE v_before timestamptz; v_after timestamptz; v_active integer;
BEGIN
  SELECT response_deadline_at INTO v_before
  FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
    AND delivery_organization_id='92000000-0000-4000-8000-000000000003'
    AND status='pending';
  IF v_before IS NULL THEN
    RAISE EXCEPTION 'expected second partner to have an active deadline before idempotency check';
  END IF;
  PERFORM private.refresh_restaurant_delivery_partner_sla('93000000-0000-4000-8000-000000000001');
  PERFORM private.refresh_restaurant_delivery_partner_sla('93000000-0000-4000-8000-000000000001');
  SELECT response_deadline_at INTO v_after
  FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
    AND delivery_organization_id='92000000-0000-4000-8000-000000000003'
    AND status='pending';
  SELECT count(*) INTO v_active
  FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
    AND status='pending' AND turn_started_at IS NOT NULL
    AND response_deadline_at>now();
  IF v_after IS DISTINCT FROM v_before OR v_active<>1 THEN
    RAISE EXCEPTION 'repeated refresh changed the active deadline or created multiple active turns';
  END IF;
END
\$sla_idempotency\$;
"

# A completed parent request must not receive a newly activated partner turn.
"${PSQL[@]}" -c "
UPDATE public.service_requests
SET status='completed'
WHERE id='93000000-0000-4000-8000-000000000001';
UPDATE public.restaurant_external_delivery_dispatch
SET status='pending',turn_started_at=NULL,response_deadline_at=NULL
WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
  AND delivery_organization_id='92000000-0000-4000-8000-000000000003';
SELECT private.refresh_restaurant_delivery_partner_sla('93000000-0000-4000-8000-000000000001');
DO \$sla_terminal\$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
      AND delivery_organization_id='92000000-0000-4000-8000-000000000003'
      AND turn_started_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'completed request activated another partner turn';
  END IF;
  PERFORM set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',false);
  IF EXISTS (
    SELECT 1 FROM public.list_external_delivery_partner_requests_sla('92000000-0000-4000-8000-000000000003')
    WHERE delivery_request_id='93000000-0000-4000-8000-000000000001'
  ) THEN
    RAISE EXCEPTION 'completed request remained actionable in the partner inbox';
  END IF;
END
\$sla_terminal\$;
"
echo "idempotency/terminal SLA passed: repeated refresh preserves deadline; completed request activates no partner"
