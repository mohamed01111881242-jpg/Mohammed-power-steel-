#!/usr/bin/env bash
set -euo pipefail
: "${SUPABASE_DB_CONTAINER:=supabase_db_maarefledger}"
PSQL=(docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Synthetic fixture only. Reset all request/dispatch state and pause cron so
# each assertion is deterministic and independent of wall-clock scheduling.
"${PSQL[@]}" -f - < "$SCRIPT_DIR/restaurant-delivery-real-concurrency-fixture.sql"
"${PSQL[@]}" -c "SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname='maaref-restaurant-partner-three-minute-sla';"

"${PSQL[@]}" <<'SQL'
DO $queue_cases$
DECLARE
  v_request uuid := '93000000-0000-4000-8000-000000000001';
  v_a uuid := '92000000-0000-4000-8000-000000000002';
  v_b uuid := '92000000-0000-4000-8000-000000000003';
  v_user_a uuid := '91000000-0000-4000-8000-000000000001';
  v_expected uuid;
  v_actual uuid;
  v_result jsonb;
  v_deadline timestamptz;
BEGIN
  -- SLA-02: equal priority uses stable FIFO by created_at, then dispatch UUID.
  UPDATE public.service_requests SET status='open',city='القاهرة',
    title='طلب توصيل خارجي: اختبار ترتيب الطابور',updated_at=now()
  WHERE id=v_request;
  UPDATE public.delivery_coverage_areas SET is_active=true,city='القاهرة'
  WHERE organization_id IN (v_a,v_b);
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=5,turn_started_at=NULL,
      response_deadline_at=NULL,responded_by=NULL,responded_at=NULL,
      response_notes=NULL,offer_id=NULL,created_at=now()-interval '1 minute'
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_a;
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=5,turn_started_at=NULL,
      response_deadline_at=NULL,responded_by=NULL,responded_at=NULL,
      response_notes=NULL,offer_id=NULL,created_at=now()-interval '2 minutes'
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_b;

  SELECT id INTO v_expected FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id=v_request AND status='pending'
  ORDER BY partner_priority,created_at,id LIMIT 1;
  PERFORM private.refresh_restaurant_delivery_partner_sla(v_request);
  SELECT id INTO v_actual FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id=v_request AND status='pending'
    AND turn_started_at IS NOT NULL AND response_deadline_at>now();
  IF v_actual IS DISTINCT FROM v_expected THEN
    RAISE EXCEPTION 'SLA-02 FIFO failed: expected dispatch %, active dispatch %',v_expected,v_actual;
  END IF;

  -- Reset the previous FIFO turn; otherwise the active B deadline would make
  -- the next refresh a no-op and the coverage assertion would be vacuous.
  UPDATE public.restaurant_external_delivery_dispatch
  SET turn_started_at=NULL,response_deadline_at=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id IN (v_a,v_b);

  -- SLA-03: an earlier company without pickup coverage cannot block a later
  -- company that covers the pickup city.
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=1,turn_started_at=NULL,
      response_deadline_at=NULL,responded_by=NULL,responded_at=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_a;
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=2,turn_started_at=NULL,
      response_deadline_at=NULL,responded_by=NULL,responded_at=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_b;
  UPDATE public.delivery_coverage_areas SET is_active=false WHERE organization_id=v_a;
  UPDATE public.delivery_coverage_areas SET is_active=true,city='القاهرة' WHERE organization_id=v_b;
  PERFORM private.refresh_restaurant_delivery_partner_sla(v_request);
  IF NOT EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request AND delivery_organization_id=v_b
      AND status='pending' AND turn_started_at IS NOT NULL AND response_deadline_at>now()
  ) OR EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request AND delivery_organization_id=v_a
      AND turn_started_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'SLA-03 pickup coverage: uncovered earlier partner blocked the eligible later partner';
  END IF;

  -- Restore both companies' pickup coverage and establish A as the active head.
  UPDATE public.delivery_coverage_areas SET is_active=true,city='القاهرة'
  WHERE organization_id IN (v_a,v_b);
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=1,turn_started_at=NULL,
      response_deadline_at=NULL,responded_by=NULL,responded_at=NULL,
      response_notes=NULL,offer_id=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_a;
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=2,turn_started_at=NULL,
      response_deadline_at=NULL,responded_by=NULL,responded_at=NULL,
      response_notes=NULL,offer_id=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_b;
  PERFORM private.refresh_restaurant_delivery_partner_sla(v_request);

  -- SLA-07 and SLA-12: rejection immediately starts the next eligible turn;
  -- repeating the same company's response is idempotent and creates no offer.
  PERFORM set_config('request.jwt.claim.sub',v_user_a::text,false);
  v_result:=public.respond_external_delivery_request(v_request,v_a,false,'SLA rejection advancement test');
  IF v_result->>'state'<>'rejected' THEN
    RAISE EXCEPTION 'SLA-07 first response did not reject: %',v_result;
  END IF;
  SELECT response_deadline_at INTO v_deadline
  FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_b;
  IF v_deadline IS NULL OR v_deadline<=now() OR NOT EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request AND delivery_organization_id=v_b
      AND status='pending' AND turn_started_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'SLA-07 rejection did not activate the next eligible partner';
  END IF;
  v_result:=public.respond_external_delivery_request(v_request,v_a,false,'duplicate response');
  IF v_result->>'state'<>'rejected' THEN
    RAISE EXCEPTION 'SLA-12 repeated response did not return stable terminal state: %',v_result;
  END IF;
  IF (SELECT response_deadline_at FROM public.restaurant_external_delivery_dispatch
      WHERE delivery_request_id=v_request AND delivery_organization_id=v_b) IS DISTINCT FROM v_deadline THEN
    RAISE EXCEPTION 'SLA-12 duplicate response changed the next partner deadline';
  END IF;
  IF EXISTS (SELECT 1 FROM public.offers WHERE request_id=v_request
      AND provider_organization_id IN (v_a,v_b)) THEN
    RAISE EXCEPTION 'SLA-12 duplicate rejection unexpectedly created an offer';
  END IF;

  -- SLA-16: cancelled requests cannot acquire a fresh actionable partner turn.
  UPDATE public.service_requests SET status='cancelled',updated_at=now() WHERE id=v_request;
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',turn_started_at=NULL,response_deadline_at=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_b;
  PERFORM private.refresh_restaurant_delivery_partner_sla(v_request);
  IF EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request AND status='pending'
      AND turn_started_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'SLA-16 cancelled request activated another partner';
  END IF;
END
$queue_cases$;
SQL

echo "SLA queue edge cases passed: equal-priority FIFO, pickup coverage, rejection advancement, duplicate-response idempotency, and cancelled-request terminal behavior"
