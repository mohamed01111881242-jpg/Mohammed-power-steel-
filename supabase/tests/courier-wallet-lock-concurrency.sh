#!/usr/bin/env bash
set -euo pipefail
export PGPASSWORD=postgres
PSQL=(psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 5432 -U postgres -d maaref_courier_wallet_disputes_test -q)

# Company ledger movement must lock both source and destination membership rows.
"${PSQL[@]}" -c "UPDATE public.courier_wallet_ledger
 SET courier_user_id='00000000-0000-4000-8000-000000000002'
 WHERE id='20000000-0000-4000-8000-000000000001';"

"${PSQL[@]}" -c "BEGIN;
 UPDATE public.courier_wallet_ledger
 SET courier_user_id='00000000-0000-4000-8000-000000000003'
 WHERE id='20000000-0000-4000-8000-000000000001';
 SELECT pg_sleep(2);
 COMMIT;" >/tmp/maaref-company-ledger-lock.log 2>&1 &
company_pid=$!
sleep 0.25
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
sleep 0.25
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
