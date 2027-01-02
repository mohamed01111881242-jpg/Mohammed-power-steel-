#!/usr/bin/env bash
set -euo pipefail
: "${SUPABASE_DB_CONTAINER:=supabase_db_maarefledger}"
PSQL=(docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"${PSQL[@]}" -f - < "$SCRIPT_DIR/restaurant-delivery-real-concurrency-fixture.sql"

request_id='93000000-0000-4000-8000-000000000001'
company_a='92000000-0000-4000-8000-000000000002'
company_b='92000000-0000-4000-8000-000000000003'
user_a='91000000-0000-4000-8000-000000000001'
user_b='91000000-0000-4000-8000-000000000002'

# Establish the deterministic SLA head before racing the two response sessions.
# Queue activation itself is covered by the dedicated runtime SLA test; this
# stress test isolates concurrent authenticated responses against a known head.
"${PSQL[@]}" -c "SELECT private.refresh_restaurant_delivery_partner_sla('$request_id');"
head_status="$("${PSQL[@]}" -A -t -c "SELECT status || '|' || (turn_started_at IS NOT NULL)::text || '|' || (response_deadline_at > now())::text FROM public.restaurant_external_delivery_dispatch WHERE delivery_request_id='$request_id' AND delivery_organization_id='$company_a';")"
if [[ "$head_status" != "pending|true|true" ]]; then
  echo "SLA fixture did not establish company A as the active head: $head_status" >&2
  exit 1
fi

# Both independent PostgreSQL sessions enter the actual authenticated RPC together.
# Company B is queued behind A; whichever obtains the parent lock first must not
# deadlock, bypass the active turn, or create an accepted offer.
timeout 25s docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -A -t -v ON_ERROR_STOP=1 -c "
  select set_config('request.jwt.claim.sub','$user_a',false);
  select public.respond_external_delivery_request('$request_id','$company_a',false,'concurrency fixture A');
" >/tmp/maaref-delivery-concurrency-a.out 2>/tmp/maaref-delivery-concurrency-a.err &
pid_a=$!
timeout 25s docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -A -t -v ON_ERROR_STOP=1 -c "
  select set_config('request.jwt.claim.sub','$user_b',false);
  select public.respond_external_delivery_request('$request_id','$company_b',false,'concurrency fixture B');
" >/tmp/maaref-delivery-concurrency-b.out 2>/tmp/maaref-delivery-concurrency-b.err &
pid_b=$!

status_a=0; status_b=0
wait "$pid_a" || status_a=$?
wait "$pid_b" || status_b=$?
if [[ "$status_a" -ne 0 || "$status_b" -ne 0 ]]; then
  echo "Concurrent response RPC failed or exceeded the 25s deadlock timeout" >&2
  cat /tmp/maaref-delivery-concurrency-a.out /tmp/maaref-delivery-concurrency-a.err >&2
  cat /tmp/maaref-delivery-concurrency-b.out /tmp/maaref-delivery-concurrency-b.err >&2
  exit 1
fi

# The first partner must have declined. The next partner may either have observed
# waiting_turn before A declined, or have declined after A advanced the queue.
# In both cases it must not be accepted and there must be no duplicate offer.
"${PSQL[@]}" -c "
DO \$assert\$
DECLARE a text; b text; accepted_count integer; offers_count integer;
BEGIN
 SELECT status INTO a FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='$request_id' AND delivery_organization_id='$company_a';
 SELECT status INTO b FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='$request_id' AND delivery_organization_id='$company_b';
 SELECT count(*) INTO accepted_count FROM public.restaurant_external_delivery_dispatch
  WHERE delivery_request_id='$request_id' AND status='accepted';
 SELECT count(*) INTO offers_count FROM public.offers
  WHERE request_id='$request_id' AND provider_organization_id IN ('$company_a','$company_b');
 IF a <> 'rejected' THEN RAISE EXCEPTION 'first partner should be rejected; got %',a; END IF;
 IF b NOT IN ('pending','rejected') THEN RAISE EXCEPTION 'queued partner entered invalid state: %',b; END IF;
 IF b='pending' AND NOT EXISTS (
   SELECT 1 FROM public.restaurant_external_delivery_dispatch
   WHERE delivery_request_id='$request_id' AND delivery_organization_id='$company_b'
     AND turn_started_at IS NOT NULL AND response_deadline_at > now()
 ) THEN RAISE EXCEPTION 'next partner was not activated with a live response deadline'; END IF;
 IF accepted_count <> 0 OR offers_count <> 0 THEN
   RAISE EXCEPTION 'decline-only concurrency test unexpectedly created accepted offers';
 END IF;
END
\$assert\$;
"
printf 'real concurrent RPC sessions completed without deadlock; partner A rejected; partner B state=%s\n' "$("${PSQL[@]}" -A -t -c "select status from public.restaurant_external_delivery_dispatch where delivery_request_id='$request_id' and delivery_organization_id='$company_b';")"
