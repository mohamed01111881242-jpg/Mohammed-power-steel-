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
  v_food_order uuid := '94000000-0000-4000-8000-000000000016';
  v_a uuid := '92000000-0000-4000-8000-000000000002';
  v_b uuid := '92000000-0000-4000-8000-000000000003';
  v_user_a uuid := '91000000-0000-4000-8000-000000000001';
  v_user_b uuid := '91000000-0000-4000-8000-000000000002';
  v_expected uuid;
  v_actual uuid;
  v_result jsonb;
  v_deadline timestamptz;
  v_pricing_rule uuid;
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

  -- SLA-09: an active company turn cannot accept without a valid, unexpired
  -- company-specific route quote. The RPC must fail closed and create no offer.
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=1,turn_started_at=NULL,
      response_deadline_at=NULL,responded_by=NULL,responded_at=NULL,
      response_notes=NULL,offer_id=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_a;
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=2,turn_started_at=NULL,
      response_deadline_at=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_b;
  DELETE FROM public.delivery_route_quotes
  WHERE delivery_request_id=v_request AND organization_id=v_a;
  PERFORM private.refresh_restaurant_delivery_partner_sla(v_request);
  IF NOT EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request AND delivery_organization_id=v_a
      AND status='pending' AND turn_started_at IS NOT NULL AND response_deadline_at>now()
  ) THEN
    RAISE EXCEPTION 'SLA-09 fixture did not activate the company whose quote is being tested';
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_user_a::text,false);
  v_result:=NULL;
  BEGIN
    v_result:=public.respond_external_delivery_request(v_request,v_a,true,'missing quote test');
    RAISE EXCEPTION 'SLA-09 accepted a company response without a valid route quote';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='SLA-09 accepted a company response without a valid route quote' THEN
      RAISE;
    END IF;
    IF position('valid company route quote' in SQLERRM)=0 THEN
      RAISE EXCEPTION 'SLA-09 failed for an unexpected reason: %',SQLERRM;
    END IF;
  END;
  IF EXISTS (
    SELECT 1 FROM public.offers
    WHERE request_id=v_request AND provider_organization_id=v_a
  ) OR NOT EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request AND delivery_organization_id=v_a
      AND status='pending' AND offer_id IS NULL
  ) THEN
    RAISE EXCEPTION 'SLA-09 missing quote failure changed dispatch state or created an offer';
  END IF;
  -- SLA-09b: a stale quote row must be rejected at runtime, not merely
  -- detected by inspecting the function source.
  INSERT INTO public.delivery_pricing_rules(
    organization_id,trip_type,base_fee_egp,price_per_km_egp,minimum_fee_egp,is_active
  ) VALUES(v_a,'in_city',0,1,0,true)
  ON CONFLICT DO NOTHING;
  SELECT id INTO v_pricing_rule
  FROM public.delivery_pricing_rules
  WHERE is_active AND trip_type='in_city'
    AND (organization_id=v_a OR organization_id IS NULL)
  ORDER BY (organization_id=v_a) DESC
  LIMIT 1;
  IF v_pricing_rule IS NULL THEN
    RAISE EXCEPTION 'SLA-09b fixture has no active pricing rule';
  END IF;
  INSERT INTO public.delivery_route_quotes(
    delivery_request_id,organization_id,pricing_rule_id,road_distance_km,
    delivery_fee_egp,quote_created_at,quote_expires_at
  ) VALUES(
    v_request,v_a,v_pricing_rule,5,25,
    now()-interval '5 minutes',now()-interval '1 minute'
  )
  ON CONFLICT(delivery_request_id,organization_id) WHERE organization_id IS NOT NULL
  DO UPDATE SET pricing_rule_id=excluded.pricing_rule_id,
    road_distance_km=excluded.road_distance_km,delivery_fee_egp=excluded.delivery_fee_egp,
    quote_created_at=excluded.quote_created_at,quote_expires_at=excluded.quote_expires_at;
  BEGIN
    v_result:=public.respond_external_delivery_request(v_request,v_a,true,'expired quote test');
    RAISE EXCEPTION 'SLA-09b accepted an expired company route quote';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='SLA-09b accepted an expired company route quote' THEN
      RAISE;
    END IF;
    IF position('valid company route quote' in SQLERRM)=0 THEN
      RAISE EXCEPTION 'SLA-09b failed for an unexpected reason: %',SQLERRM;
    END IF;
  END;
  IF EXISTS (
    SELECT 1 FROM public.offers
    WHERE request_id=v_request AND provider_organization_id=v_a
  ) THEN
    RAISE EXCEPTION 'SLA-09b expired quote rejection unexpectedly created an offer';
  END IF;
  DELETE FROM public.delivery_route_quotes
  WHERE delivery_request_id=v_request AND organization_id=v_a;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='private' AND p.proname='respond_external_delivery_request_without_sla'
      AND position('quote_expires_at>now()' in pg_get_functiondef(p.oid))>0
  ) THEN
    RAISE EXCEPTION 'SLA-09 acceptance implementation no longer filters expired quotes';
  END IF;

  -- SLA-10: use a genuinely eligible restaurant food-delivery request.
  -- The dispatch RPC returns not_eligible unless the delivery has a ready
  -- parent food order and a valid route snapshot; assert the real free-courier
  -- state instead of allowing a vacuous no-op to satisfy this case.
  -- The parent food-order insert runs its real subscription-limit trigger;
  -- use the fixture restaurant owner identity, which is also the courier test
  -- user, rather than a postgres session with no authenticated organization.
  PERFORM set_config('request.jwt.claim.sub',v_user_a::text,false);
  INSERT INTO public.service_requests(
    id,organization_id,created_by,request_type,title,details,city,status,is_public,
    targeted_provider_organization_id
  ) VALUES (
    v_food_order,'92000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000001','food_order',
    'SLA courier priority parent','Disposable ready food order','القاهرة','open',false,
    '92000000-0000-4000-8000-000000000001'
  ) ON CONFLICT(id) DO UPDATE SET status='open',
    targeted_provider_organization_id=excluded.targeted_provider_organization_id;
  INSERT INTO public.restaurant_order_operations(request_id,restaurant_organization_id,status)
  VALUES(v_food_order,'92000000-0000-4000-8000-000000000001','ready')
  ON CONFLICT(request_id) DO UPDATE SET status='ready';
  -- Earlier delivery/SLA cases may have left a synthetic child linked to this
  -- reused parent UUID. Release that fixture-only link before assigning the
  -- dedicated SLA-10 request, preserving the one-child-per-food-order invariant.
  UPDATE public.service_requests
  SET parent_request_id=NULL,updated_at=now()
  WHERE parent_request_id=v_food_order AND id<>v_request;
  UPDATE public.service_requests SET status='open',parent_request_id=v_food_order,updated_at=now()
  WHERE id=v_request;
  INSERT INTO public.delivery_route_details(
    delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
    dropoff_address,dropoff_latitude,dropoff_longitude
  ) VALUES (
    v_request,'91000000-0000-4000-8000-000000000001','in_city',
    'نقطة استلام اختبارية',30.10,31.20,'نقطة تسليم اختبارية',30.11,31.21
  ) ON CONFLICT(delivery_request_id) DO UPDATE SET
    pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
    dropoff_latitude=excluded.dropoff_latitude,dropoff_longitude=excluded.dropoff_longitude,
    trip_type=excluded.trip_type;
  -- An accepted Maaref courier assignment is an unambiguous active platform
  -- assignment and does not depend on fabricating courier eligibility.
  UPDATE public.service_requests SET status='open',updated_at=now() WHERE id=v_request;
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=1,turn_started_at=NULL,response_deadline_at=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_a;
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='pending',partner_priority=2,turn_started_at=NULL,response_deadline_at=NULL
  WHERE delivery_request_id=v_request AND delivery_organization_id=v_b;
  INSERT INTO public.platform_delivery_assignments(delivery_request_id,courier_user_id,status)
  VALUES(v_request,v_user_a,'accepted')
  ON CONFLICT(delivery_request_id) DO UPDATE
    SET courier_user_id=excluded.courier_user_id,status='accepted',
        offered_at=now(),responded_at=now(),picked_up_at=NULL,delivered_at=NULL,updated_at=now();
  v_result:=private.dispatch_ready_restaurant_food_order(v_request);
  IF v_result->>'state'<>'platform_assignment_active' THEN
    RAISE EXCEPTION 'SLA-10 fixture did not activate real Maaref courier precedence: %',v_result;
  END IF;
  PERFORM private.refresh_restaurant_delivery_partner_sla(v_request);
  IF (SELECT count(*) FROM public.restaurant_external_delivery_dispatch
      WHERE delivery_request_id=v_request AND status='pending')<>2 THEN
    RAISE EXCEPTION 'SLA-10 active Maaref courier offer did not preserve both company partners in waiting state';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request AND status='pending'
      AND (turn_started_at IS NOT NULL OR response_deadline_at IS NOT NULL)
  ) THEN
    RAISE EXCEPTION 'SLA-10 company response clock started while Maaref courier offer was active';
  END IF;
  DELETE FROM public.platform_delivery_assignments WHERE delivery_request_id=v_request;
  PERFORM private.refresh_restaurant_delivery_partner_sla(v_request);
  IF NOT EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request AND delivery_organization_id=v_a
      AND status='pending' AND turn_started_at IS NOT NULL
      AND response_deadline_at>now()
  ) THEN
    RAISE EXCEPTION 'SLA-10 company queue did not resume after Maaref courier offer ended';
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
  ) THEN
    RAISE EXCEPTION 'SLA-16 cancelled request retained an actionable pending partner';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.restaurant_external_delivery_dispatch
    WHERE delivery_request_id=v_request
      AND status='cancelled'
      AND (turn_started_at IS NOT NULL OR response_deadline_at IS NOT NULL)
  ) THEN
    RAISE EXCEPTION 'SLA-16 terminal partner dispatch retained a live SLA clock';
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_user_b::text,false);
  IF EXISTS (
    SELECT 1 FROM public.list_external_delivery_partner_requests_sla(v_b)
    WHERE delivery_request_id=v_request
  ) THEN
    RAISE EXCEPTION 'SLA-16 cancelled request remained visible in the partner inbox';
  END IF;
END
$queue_cases$;
SQL

echo "SLA queue edge cases passed: equal-priority FIFO, pickup coverage, rejection advancement, duplicate-response idempotency, and cancelled-request terminal behavior"
