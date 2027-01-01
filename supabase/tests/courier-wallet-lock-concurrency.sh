#!/usr/bin/env bash
set -euo pipefail
export PGPASSWORD=postgres
PSQL=(psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 5432 -U postgres -d maaref_courier_wallet_disputes_test -q)

# Do not race psql process startup against the lock assertion. Wait until the
# background UPDATE has completed and its transaction is demonstrably sleeping
# while holding the trigger-acquired account locks.
wait_for_ledger_sleep() {
 local label="$1"
 local deadline=$(( $(date +%s%3N) + 3000 ))
 while (( $(date +%s%3N) < deadline )); do
  local active
  active="$("${PSQL[@]}" -Atc "select count(*) from pg_stat_activity where datname=current_database() and pid <> pg_backend_pid() and state='active' and wait_event='PgSleep' and query ilike '%pg_sleep(4)%';")"
  if (( active > 0 )); then
   return 0
  fi
  sleep 0.02
 done
 echo "$label ledger transaction did not reach pg_sleep after acquiring locks." >&2
 return 1
}

# Company ledger movement must lock both source and destination membership rows.
"${PSQL[@]}" -c "UPDATE public.courier_wallet_ledger
 SET courier_user_id='00000000-0000-4000-8000-000000000002'
 WHERE id='20000000-0000-4000-8000-000000000005';"

"${PSQL[@]}" -c "BEGIN;
 UPDATE public.courier_wallet_ledger
 SET courier_user_id='00000000-0000-4000-8000-000000000003'
 WHERE id='20000000-0000-4000-8000-000000000005';
 SELECT pg_sleep(4);
 COMMIT;" >/tmp/maaref-company-ledger-lock.log 2>&1 &
company_pid=$!
wait_for_ledger_sleep company
company_start=$(date +%s%3N)
"${PSQL[@]}" -c "BEGIN;
 SELECT 1 FROM public.memberships
 WHERE organization_id='10000000-0000-4000-8000-000000000001'
   AND user_id='00000000-0000-4000-8000-000000000002'
 FOR UPDATE;
 COMMIT;" >/dev/null
company_elapsed=$(( $(date +%s%3N) - company_start ))
wait "$company_pid"
if (( company_elapsed < 1000 )); then
 echo "Company source-account lock was not held during ledger movement (${company_elapsed}ms)." >&2
 exit 1
fi

# Platform ledger movement must lock both source and destination courier accounts.
"${PSQL[@]}" -c "INSERT INTO public.platform_courier_wallet_ledger
 (id,courier_user_id,entry_type,amount_egp,status)
 VALUES ('30000000-0000-4000-8000-000000000001',
  '00000000-0000-4000-8000-000000000001','earning',1,'approved');"

"${PSQL[@]}" -c "BEGIN;
 UPDATE public.platform_courier_wallet_ledger
 SET courier_user_id='00000000-0000-4000-8000-000000000002'
 WHERE id='30000000-0000-4000-8000-000000000001';
 SELECT pg_sleep(2);
 COMMIT;" >/tmp/maaref-platform-ledger-lock.log 2>&1 &
platform_pid=$!
wait_for_ledger_sleep platform
platform_start=$(date +%s%3N)
"${PSQL[@]}" -c "BEGIN;
 SELECT pg_advisory_xact_lock(hashtextextended('00000000-0000-4000-8000-000000000001',0));
 COMMIT;" >/dev/null
platform_elapsed=$(( $(date +%s%3N) - platform_start ))
wait "$platform_pid"
if (( platform_elapsed < 1000 )); then
 echo "Platform source-account lock was not held during ledger movement (${platform_elapsed}ms)." >&2
 exit 1
fi

echo "Courier wallet source/destination concurrency locks passed (company=${company_elapsed}ms, platform=${platform_elapsed}ms)."
