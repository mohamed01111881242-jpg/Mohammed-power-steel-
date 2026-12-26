#!/usr/bin/env bash
set -euo pipefail
: "${SUPABASE_DB_CONTAINER:=supabase_db_maarefledger}"
PSQL=(docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"${PSQL[@]}" -f - < "$SCRIPT_DIR/restaurant-delivery-acceptance-concurrency-fixture.sql"

request_id='94000000-0000-4000-8000-000000000001'
company_a='92000000-0000-4000-8000-000000000002'
company_b='92000000-0000-4000-8000-000000000003'
user_a='91000000-0000-4000-8000-000000000001'
user_b='91000000-0000-4000-8000-000000000002'

timeout 25s docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -A -t -v ON_ERROR_STOP=1 -c "
 select set_config('request.jwt.claim.sub','$user_a',false);
 select public.respond_external_delivery_request('$request_id','$company_a',true,'acceptance race A');
" >/tmp/maaref-delivery-acceptance-a.out 2>/tmp/maaref-delivery-acceptance-a.err &
pid_a=$!
timeout 25s docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -A -t -v ON_ERROR_STOP=1 -c "
 select set_config('request.jwt.claim.sub','$user_b',false);
 select public.respond_external_delivery_request('$request_id','$company_b',true,'acceptance race B');
" >/tmp/maaref-delivery-acceptance-b.out 2>/tmp/maaref-delivery-acceptance-b.err &
pid_b=$!

status_a=0; status_b=0
wait "$pid_a" || status_a=$?
wait "$pid_b" || status_b=$?
if [[ "$status_a" -ne 0 || "$status_b" -ne 0 ]]; then
 echo "Concurrent acceptance RPC failed or exceeded the 25s deadlock timeout" >&2
 cat /tmp/maaref-delivery-acceptance-a.out /tmp/maaref-delivery-acceptance-a.err >&2
 cat /tmp/maaref-delivery-acceptance-b.out /tmp/maaref-delivery-acceptance-b.err >&2
 exit 1
fi

"${PSQL[@]}" -c "
DO \\$assert\\$
DECLARE accepted_dispatches integer; accepted_offers integer; total_offers integer;
BEGIN
 SELECT count(*) INTO accepted_dispatches FROM public.restaurant_external_delivery_dispatch
 WHERE delivery_request_id='$request_id' AND status='accepted';
 SELECT count(*) INTO accepted_offers FROM public.offers
 WHERE request_id='$request_id' AND status='accepted'
   AND provider_organization_id IN ('$company_a','$company_b');
 SELECT count(*) INTO total_offers FROM public.offers
 WHERE request_id='$request_id' AND provider_organization_id IN ('$company_a','$company_b');
 IF accepted_dispatches <> 1 THEN
  RAISE EXCEPTION 'expected exactly one accepted partner dispatch; got %',accepted_dispatches;
 END IF;
 IF accepted_offers <> 1 OR total_offers <> 1 THEN
  RAISE EXCEPTION 'expected exactly one accepted offer and no duplicate offer; accepted %, total %',accepted_offers,total_offers;
 END IF;
END
\\$assert\\$;
"
echo "simultaneous acceptance race passed: exactly one company accepted and exactly one offer was created"
