#!/usr/bin/env bash
set -euo pipefail

DB_CONTAINER="supabase_db_maarefledger"
TRIP_ID="00000000-0000-0000-0000-000000000206"
docker exec -i "$DB_CONTAINER" psql -U postgres -d postgres -v ON_ERROR_STOP=1 < supabase/tests/bus-booking-concurrency-fixture.sql

run_rpc() {
  local user_id="$1"
  local sql="$2"
  docker exec "$DB_CONTAINER" psql -U postgres -d postgres -X -At -v ON_ERROR_STOP=1 -c "
    begin;
    set local role authenticated;
    select set_config('request.jwt.claim.sub', '$user_id', true);
    $sql
    commit;
  "
}

run_booking() {
  local user_id="$1"
  local output="$2"
  run_rpc "$user_id" "select public.bus_book_seats(
    '$TRIP_ID', 1, 30.000000, 31.000000, 'CI Boarding',
    30.001000, 31.001000, 'CI Alighting'
  );" > "$output" 2>&1
}

set +e
run_booking "00000000-0000-0000-0000-000000000102" /tmp/bus-book-a.log &
pid_a=$!
run_booking "00000000-0000-0000-0000-000000000103" /tmp/bus-book-b.log &
pid_b=$!
wait "$pid_a"; status_a=$?
wait "$pid_b"; status_b=$?
set -e

successes=0
grep -q '"ok": true' /tmp/bus-book-a.log && successes=$((successes + 1)) || true
grep -q '"ok": true' /tmp/bus-book-b.log && successes=$((successes + 1)) || true
if [[ "$successes" -ne 1 ]]; then
  echo "Expected exactly one successful bus booking; got $successes"
  cat /tmp/bus-book-a.log /tmp/bus-book-b.log
  exit 1
fi

if grep -q '"ok": true' /tmp/bus-book-a.log; then
  winner_user="00000000-0000-0000-0000-000000000102"
  loser_user="00000000-0000-0000-0000-000000000103"
  winner_log="/tmp/bus-book-a.log"
else
  winner_user="00000000-0000-0000-0000-000000000103"
  loser_user="00000000-0000-0000-0000-000000000102"
  winner_log="/tmp/bus-book-b.log"
fi
booking_id="$(grep -oE '"booking_id": "[0-9a-f-]+"' "$winner_log" | head -1 | cut -d '"' -f 4)"
if [[ -z "$booking_id" ]]; then
  echo "Could not extract the winning booking id"
  cat "$winner_log"
  exit 1
fi

# The losing customer waits for the seat; cancellation must promote them atomically.
run_rpc "$loser_user" "select public.bus_join_waitlist(
  '$TRIP_ID',1,30.000000,31.000000,'CI Boarding',
  30.001000,31.001000,'CI Alighting'
);" > /tmp/bus-waitlist-b.log
grep -q '"ok": true' /tmp/bus-waitlist-b.log
run_rpc "$winner_user" "select public.bus_cancel_booking('$booking_id');" > /tmp/bus-cancel.log
grep -q '"ok": true' /tmp/bus-cancel.log

promoted_booking_id="$(docker exec "$DB_CONTAINER" psql -U postgres -d postgres -X -At -v ON_ERROR_STOP=1 -c "
  select id from public.bus_bookings
  where trip_id='$TRIP_ID' and customer_id='$loser_user' and status='confirmed';
")"
if [[ -z "$promoted_booking_id" ]]; then
  echo "Cancellation did not promote the waiting customer"
  exit 1
fi

# Add another waiter, then mark the promoted booking no-show as the trip's driver.
run_rpc "00000000-0000-0000-0000-000000000104" "select public.bus_join_waitlist(
  '$TRIP_ID',1,30.000000,31.000000,'CI Boarding',
  30.001000,31.001000,'CI Alighting'
);" > /tmp/bus-waitlist-c.log
grep -q '"ok": true' /tmp/bus-waitlist-c.log
run_rpc "00000000-0000-0000-0000-000000000101" "select public.bus_set_booking_status('$promoted_booking_id','no_show');" > /tmp/bus-no-show.log
grep -q '"ok": true' /tmp/bus-no-show.log

# A second waiter is promoted by the no-show; verify seat and lifecycle invariants.
docker exec "$DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1 -c "
do \$assert\$
declare
  v_confirmed integer;
  v_cancelled integer;
  v_no_show integer;
  v_promoted_waiters integer;
  v_available integer;
begin
  select count(*) filter (where status='confirmed'),
         count(*) filter (where status='cancelled'),
         count(*) filter (where status='no_show')
    into v_confirmed,v_cancelled,v_no_show
  from public.bus_bookings where trip_id='$TRIP_ID';
  select count(*) into v_promoted_waiters
  from public.bus_waitlist where trip_id='$TRIP_ID' and status='promoted';
  select available_seats into v_available
  from public.bus_trips where id='$TRIP_ID';
  if v_confirmed<>1 or v_cancelled<>1 or v_no_show<>1
     or v_promoted_waiters<>2 or v_available<>0 then
    raise exception 'bus lifecycle invariant failed: confirmed %, cancelled %, no_show %, promoted %, available %',
      v_confirmed,v_cancelled,v_no_show,v_promoted_waiters,v_available;
  end if;
  if not exists (
    select 1 from public.bus_bookings
    where trip_id='$TRIP_ID' and customer_id='00000000-0000-0000-0000-000000000104' and status='confirmed'
  ) then
    raise exception 'no-show did not promote the next waiting customer';
  end if;
end
\$assert\$;
"
echo "PASS: one-seat concurrent booking prevented oversell; cancellation and no-show each promoted the next waiter."
