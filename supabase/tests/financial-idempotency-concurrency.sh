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

# Different idempotency keys compete for the remaining invoice balance.
central_cap_a="select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false); select set_config('test.platform_admin','true',false); select public.commercial_owner_confirm_central_payment_v2('30000000-0000-4000-8000-000000000003',600::numeric,'50000000-0000-4000-8000-000000000005','COMPETING-CENTRAL-A');"
central_cap_b="select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false); select set_config('test.platform_admin','true',false); select public.commercial_owner_confirm_central_payment_v2('30000000-0000-4000-8000-000000000003',600,'50000000-0000-4000-8000-000000000006','COMPETING-CENTRAL-B');"
psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$central_cap_a" >/tmp/central-cap-a.out 2>/tmp/central-cap-a.err &
pid_a=$!
psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$central_cap_b" >/tmp/central-cap-b.out 2>/tmp/central-cap-b.err &
pid_b=$!
set +e
wait "$pid_a"; central_cap_status_a=$?
wait "$pid_b"; central_cap_status_b=$?
set -e
if [[ "$central_cap_status_a" -eq 0 && "$central_cap_status_b" -ne 0 ]]; then
  grep -Eqi 'exceeds invoice amount' /tmp/central-cap-b.err
elif [[ "$central_cap_status_b" -eq 0 && "$central_cap_status_a" -ne 0 ]]; then
  grep -Eqi 'exceeds invoice amount' /tmp/central-cap-a.err
else
  echo "Expected one central payment success and one invoice-cap rejection" >&2
  cat /tmp/central-cap-a.out /tmp/central-cap-a.err /tmp/central-cap-b.out /tmp/central-cap-b.err >&2
  exit 1
fi

remit_cap_a="select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false); select public.commercial_reseller_report_remittance_v2('30000000-0000-4000-8000-000000000004',500::numeric,'50000000-0000-4000-8000-000000000009','COMPETING-REMITTANCE-A');"
remit_cap_b="select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false); select public.commercial_reseller_report_remittance_v2('30000000-0000-4000-8000-000000000004',500,'50000000-0000-4000-8000-000000000010','COMPETING-REMITTANCE-B');"
psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$remit_cap_a" >/tmp/remit-cap-a.out 2>/tmp/remit-cap-a.err &
pid_a=$!
psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$remit_cap_b" >/tmp/remit-cap-b.out 2>/tmp/remit-cap-b.err &
pid_b=$!
set +e
wait "$pid_a"; remit_cap_status_a=$?
wait "$pid_b"; remit_cap_status_b=$?
set -e
if [[ "$remit_cap_status_a" -eq 0 && "$remit_cap_status_b" -ne 0 ]]; then
  grep -Eqi 'exceeds Maaref amount due' /tmp/remit-cap-b.err
elif [[ "$remit_cap_status_b" -eq 0 && "$remit_cap_status_a" -ne 0 ]]; then
  grep -Eqi 'exceeds Maaref amount due' /tmp/remit-cap-a.err
else
  echo "Expected one reseller remittance success and one due-cap rejection" >&2
  cat /tmp/remit-cap-a.out /tmp/remit-cap-a.err /tmp/remit-cap-b.out /tmp/remit-cap-b.err >&2
  exit 1
fi

central_count="$("\${PSQL[@]}" -A -t -c "select count(*) from commercial.financial_ledger where invoice_id='30000000-0000-4000-8000-000000000003' and event_type='central_payment_confirmed';")"
central_sum="$("\${PSQL[@]}" -A -t -c "select coalesce(sum(amount),0) from commercial.financial_ledger where invoice_id='30000000-0000-4000-8000-000000000003' and event_type='central_payment_confirmed';")"
remit_count="$("\${PSQL[@]}" -A -t -c "select count(*) from commercial.settlement_records where invoice_id='30000000-0000-4000-8000-000000000004';")"
remit_ledger_count="$("\${PSQL[@]}" -A -t -c "select count(*) from commercial.financial_ledger where invoice_id='30000000-0000-4000-8000-000000000004' and event_type='reseller_remittance_reported';")"
remit_sum="$("\${PSQL[@]}" -A -t -c "select coalesce(sum(amount),0) from commercial.settlement_records where invoice_id='30000000-0000-4000-8000-000000000004';")"
test "$central_count" = "2"
test "$central_sum" = "725.00"
test "$remit_count" = "2"
test "$remit_ledger_count" = "2"
test "$remit_sum" = "625.00"

printf 'concurrent central retry: one ledger row, stable result %s\n' "$central_a"
printf 'concurrent reseller retry: one settlement and one ledger row, stable result %s\n' "$remit_a"
printf 'competing central keys: exactly one 600 payment accepted; total confirmed %s\n' "$central_sum"
printf 'competing reseller keys: exactly one 500 remittance accepted; total reported %s\n' "$remit_sum"
