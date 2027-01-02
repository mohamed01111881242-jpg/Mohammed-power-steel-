#!/usr/bin/env bash
set -euo pipefail

DB_CONTAINER="supabase_db_maarefledger"
docker exec -i "$DB_CONTAINER" psql -U postgres -d postgres -v ON_ERROR_STOP=1 < supabase/tests/bus-booking-concurrency-fixture.sql

run_booking() {
  local user_id="$1"
  local output="$2"
  docker exec "$DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1 -c "
    begin;
    set local role authenticated;
    select set_config('request.jwt.claim.sub', '$user_id', true);
    select public.bus_book_seats(
      '00000000-0000-0000-0000-000000000206',
      1, 30.000000, 31.000000, 'CI Boarding',
      30.001000, 31.001000, 'CI Alighting'
    );
    commit;
  " > "$output" 2>&1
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

docker exec "$DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1 -c "
do \$assert\$
declare v_count integer; v_seats integer; v_available integer; v_status text;
begin
 select count(*),coalesce(sum(seats_count),0) into v_count,v_seats
 from public.bus_bookings
 where trip_id='00000000-0000-0000-0000-000000000206' and status in ('confirmed','boarded');
 select available_seats,status into v_available,v_status
 from public.bus_trips where id='00000000-0000-0000-0000-000000000206';
 if v_count<>1 or v_seats<>1 or v_available<>0 or v_status<>'full' then
   raise exception 'bus oversell invariant failed: bookings %, seats %, available %, status %',v_count,v_seats,v_available,v_status;
 end if;
end
\$assert\$;
"
echo "PASS: two concurrent authenticated seat-booking RPCs produced exactly one booking for one available seat."
