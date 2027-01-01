#!/usr/bin/env bash
set -euo pipefail
: "${SUPABASE_DB_CONTAINER:=supabase_db_maarefledger}"
PSQL=(docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"${PSQL[@]}" -f - < "$SCRIPT_DIR/sports-booking-real-concurrency-fixture.sql"

court_id='c3000000-0000-4000-8000-000000000001'
customer_a='c1000000-0000-4000-8000-000000000002'
customer_b='c1000000-0000-4000-8000-000000000003'
start_sql="((date_trunc('day', now() at time zone 'Africa/Cairo') + interval '1 day 18 hours') at time zone 'Africa/Cairo')"
end_sql="($start_sql + interval '1 hour')"

# Two independent PostgreSQL sessions race for the exact same one-hour slot.
timeout 25s docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -A -t -v ON_ERROR_STOP=1 -c "
 select set_config('request.jwt.claim.sub','$customer_a',false);
 select pg_sleep(1);
 select public.sports_create_booking('$court_id',$start_sql,$end_sql,'Concurrency Test Player A','01012345671','concurrency race A');
" >/tmp/maaref-sports-booking-race-a.out 2>/tmp/maaref-sports-booking-race-a.err &
pid_a=$!
timeout 25s docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -A -t -v ON_ERROR_STOP=1 -c "
 select set_config('request.jwt.claim.sub','$customer_b',false);
 select pg_sleep(1);
 select public.sports_create_booking('$court_id',$start_sql,$end_sql,'Concurrency Test Player B','01012345672','concurrency race B');
" >/tmp/maaref-sports-booking-race-b.out 2>/tmp/maaref-sports-booking-race-b.err &
pid_b=$!

status_a=0; status_b=0
wait "$pid_a" || status_a=$?
wait "$pid_b" || status_b=$?
if { [[ "$status_a" -eq 0 && "$status_b" -eq 0 ]] || [[ "$status_a" -ne 0 && "$status_b" -ne 0 ]]; }; then
 echo "Expected exactly one successful booking RPC and one conflict; got exit codes A=$status_a B=$status_b" >&2
 cat /tmp/maaref-sports-booking-race-a.out /tmp/maaref-sports-booking-race-a.err >&2
 cat /tmp/maaref-sports-booking-race-b.out /tmp/maaref-sports-booking-race-b.err >&2
 exit 1
fi

# A losing session is valid only when PostgreSQL reports the expected
# exclusion-conflict message. Auth, fixture, timeout, or unrelated SQL errors
# must never be mistaken for a successful concurrency rejection.
if [[ "$status_a" -ne 0 ]]; then
 loser_err=/tmp/maaref-sports-booking-race-a.err
else
 loser_err=/tmp/maaref-sports-booking-race-b.err
fi
if ! grep -Fq 'This court time was just booked by someone else; choose another time' "$loser_err"; then
 echo "The losing booking session did not fail with the expected slot-conflict message." >&2
 cat /tmp/maaref-sports-booking-race-a.out /tmp/maaref-sports-booking-race-a.err >&2
 cat /tmp/maaref-sports-booking-race-b.out /tmp/maaref-sports-booking-race-b.err >&2
 exit 1
fi

"${PSQL[@]}" -c "
DO \$assert\$
DECLARE v_count integer; v_distinct_customers integer;
BEGIN
 SELECT count(*),count(distinct customer_user_id)
 INTO v_count,v_distinct_customers
 FROM public.sports_bookings
 WHERE court_id='$court_id'
  AND starts_at=$start_sql AND ends_at=$end_sql
  AND status in ('requested','support_review','owner_confirmation_pending','confirmed');
 IF v_count <> 1 OR v_distinct_customers <> 1 THEN
  RAISE EXCEPTION 'Expected exactly one active booking winner; rows %, customers %',v_count,v_distinct_customers;
 END IF;
END
\$assert\$;
"
echo "sports booking concurrency passed: one independent session won; the overlapping session was rejected"
