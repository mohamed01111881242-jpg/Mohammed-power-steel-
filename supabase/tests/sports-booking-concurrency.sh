#!/usr/bin/env bash
set -euo pipefail

: "${PGHOST:=127.0.0.1}"
: "${PGPORT:=5432}"
: "${PGUSER:=postgres}"
: "${PGDATABASE:=maaref_test}"
: "${PGPASSWORD:=postgres}"
export PGHOST PGPORT PGUSER PGDATABASE PGPASSWORD

court_id="90000000-0000-4000-8000-000000000001"
facility_id="90000000-0000-4000-8000-000000000002"
owner_id="00000000-0000-4000-8000-000000000002"
admin_id="00000000-0000-4000-8000-000000000001"
customer_a="00000000-0000-4000-8000-000000000003"
customer_b="00000000-0000-4000-8000-000000000004"
booking_start="2030-01-07 14:00:00+02"
booking_end="2030-01-07 15:00:00+02"

tmp="$(mktemp -d)"
cleanup() {
  if [[ -n "${pid_a:-}" ]]; then wait "$pid_a" 2>/dev/null || true; fi
  rm -rf "$tmp"
  psql -v ON_ERROR_STOP=1 -qAtc "delete from public.sports_booking_events where booking_id in (select id from public.sports_bookings where court_id='$court_id'); delete from public.sports_bookings where court_id='$court_id'; delete from public.sports_facilities where id='$facility_id';" >/dev/null
}
trap cleanup EXIT

psql -v ON_ERROR_STOP=1 -q <<SQL
insert into auth.users(id) values
 ('$admin_id'),('$owner_id'),('$customer_a'),('$customer_b')
on conflict (id) do nothing;
insert into public.platform_admins(user_id) values ('$admin_id') on conflict (user_id) do nothing;
select set_config('request.jwt.claim.sub','$admin_id',false);
insert into public.sports_facilities(id,owner_user_id,name,address,city,is_approved)
values ('$facility_id','$owner_id','Concurrency Test Facility','123 Test Street','Cairo',true);
insert into public.sports_courts(id,facility_id,name,sport_type,surface_type)
values ('$court_id','$facility_id','Concurrency Test Court','football','artificial grass');
insert into public.sports_court_hours(court_id,weekday,opens_at,closes_at,is_closed)
values ('$court_id',1,'08:00','22:00',false);
insert into public.sports_court_pricing(court_id,weekday,starts_at,ends_at,duration_minutes,price)
values ('$court_id',1,'08:00','22:00',60,100);
SQL

cat >"$tmp/session-a.sql" <<SQL
begin;
insert into public.sports_bookings(court_id,customer_user_id,starts_at,ends_at,amount,status)
values ('$court_id','$customer_a','$booking_start','$booking_end',100,'requested');
select pg_sleep(3);
commit;
SQL
cat >"$tmp/session-b.sql" <<SQL
begin;
insert into public.sports_bookings(court_id,customer_user_id,starts_at,ends_at,amount,status)
values ('$court_id','$customer_b','$booking_start','$booking_end',100,'requested');
commit;
SQL

psql -v ON_ERROR_STOP=1 -q -f "$tmp/session-a.sql" >"$tmp/a.log" 2>&1 &
pid_a=$!
sleep 0.5
set +e
psql -v ON_ERROR_STOP=1 -q -f "$tmp/session-b.sql" >"$tmp/b.log" 2>&1
status_b=$?
set -e
wait "$pid_a"
pid_a=""

if [[ "$status_b" -eq 0 ]]; then
  echo "FAIL: second concurrent booking unexpectedly succeeded"
  cat "$tmp/b.log"
  exit 1
fi
if ! grep -Eqi 'exclusion constraint|23P01|conflicting key value violates exclusion' "$tmp/b.log"; then
  echo "FAIL: second session failed for an unexpected reason"
  cat "$tmp/b.log"
  exit 1
fi

counts="$(psql -v ON_ERROR_STOP=1 -qAtc "select (select count(*) from public.sports_bookings where court_id='$court_id' and status in ('requested','confirmed')) || ':' || (select count(*) from public.sports_booking_events e join public.sports_bookings b on b.id=e.booking_id where b.court_id='$court_id');")"
if [[ "$counts" != "1:1" ]]; then
  echo "FAIL: expected exactly one active booking and one audit event; got $counts"
  exit 1
fi

echo "PASS: two independent PostgreSQL sessions raced for the same interval; one committed, one received exclusion violation, and exactly one active booking plus one audit event remained."
