#!/usr/bin/env bash
set -euo pipefail
DB_CONTAINER="supabase_db_maarefledger"
restore_cron() {
  docker exec "$DB_CONTAINER" psql -U postgres -d postgres -v ON_ERROR_STOP=1 -c "update cron.job set active=true where jobname='marsool-freelance-dispatch-every-minute';" >/dev/null
}
trap restore_cron EXIT
docker exec -i "$DB_CONTAINER" psql -U postgres -d postgres -v ON_ERROR_STOP=1 < supabase/tests/marsool-freelance-dispatch-concurrency-fixture.sql
docker exec "$DB_CONTAINER" psql -U postgres -d postgres -v ON_ERROR_STOP=1 -c "select public.marsool_run_freelance_dispatch_scheduler();" >/tmp/marsool-scheduler-a.log 2>&1 &
pid_a=$!
docker exec "$DB_CONTAINER" psql -U postgres -d postgres -v ON_ERROR_STOP=1 -c "select public.marsool_run_freelance_dispatch_scheduler();" >/tmp/marsool-scheduler-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
wait "$pid_b"
docker exec "$DB_CONTAINER" psql -U postgres -d postgres -v ON_ERROR_STOP=1 <<'SQL'
do $test$
declare v_count integer; v_requests integer;
begin
 select count(*),count(distinct request_id) into v_count,v_requests
 from public.marsool_dispatch_assignments
 where courier_user_id='95400000-0000-4000-8000-000000000001'
   and courier_kind='freelance'
   and (assignment_status='accepted' or (assignment_status='offered' and expires_at>now()));
 if v_count<>1 or v_requests<>1 then
  raise exception 'Concurrent scheduler runs must create exactly one active offer for one courier; got %, requests %',v_count,v_requests;
 end if;
end
$test$;
SQL
restore_cron
trap - EXIT
echo "Marsool concurrent dispatch scheduler test passed: one courier received exactly one active offer."
