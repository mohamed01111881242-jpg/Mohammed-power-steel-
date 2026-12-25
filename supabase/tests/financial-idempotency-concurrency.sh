#!/usr/bin/env bash
set -euo pipefail
: "${DATABASE_URL:?DATABASE_URL is required}"
PSQL=(psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL")

central_sql="select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false); select set_config('test.platform_admin','true',false); select public.commercial_owner_confirm_central_payment_v2('30000000-0000-4000-8000-000000000003',125,'50000000-0000-4000-8000-000000000003','CONCURRENT-CENTRAL');"
remittance_sql="select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false); select public.commercial_reseller_report_remittance_v2('30000000-0000-4000-8000-000000000004',125,'50000000-0000-4000-8000-000000000004','CONCURRENT-WIRE');"

psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$central_sql" > /tmp/central-a.out &
pid_a=$!
psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$central_sql" > /tmp/central-b.out &
pid_b=$!
wait "$pid_a"
wait "$pid_b"
central_a="$(tail -n 1 /tmp/central-a.out)"
central_b="$(tail -n 1 /tmp/central-b.out)"
test -n "$central_a" && test "$central_a" = "$central_b"

psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$remittance_sql" > /tmp/remit-a.out &
pid_a=$!
psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$remittance_sql" > /tmp/remit-b.out &
pid_b=$!
wait "$pid_a"
wait "$pid_b"
remit_a="$(tail -n 1 /tmp/remit-a.out)"
remit_b="$(tail -n 1 /tmp/remit-b.out)"
test -n "$remit_a" && test "$remit_a" = "$remit_b"

central_count="$("${PSQL[@]}" -A -t -c "select count(*) from commercial.financial_ledger where invoice_id='30000000-0000-4000-8000-000000000003' and event_type='central_payment_confirmed';")"
remit_count="$("${PSQL[@]}" -A -t -c "select count(*) from commercial.settlement_records where invoice_id='30000000-0000-4000-8000-000000000004';")"
remit_ledger_count="$("${PSQL[@]}" -A -t -c "select count(*) from commercial.financial_ledger where invoice_id='30000000-0000-4000-8000-000000000004' and event_type='reseller_remittance_reported';")"
test "$central_count" = "1"
test "$remit_count" = "1"
test "$remit_ledger_count" = "1"

printf 'concurrent central retry: one ledger row, stable result %s\n' "$central_a"
printf 'concurrent reseller retry: one settlement and one ledger row, stable result %s\n' "$remit_a"
