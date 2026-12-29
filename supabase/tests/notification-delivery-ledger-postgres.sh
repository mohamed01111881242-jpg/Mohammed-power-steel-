#!/usr/bin/env bash
set -euo pipefail
: "${DATABASE_URL:?DATABASE_URL must point to the disposable CI database}"
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f supabase/tests/notification-delivery-ledger-postgres-fixture.sql
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f supabase/tests/notification-delivery-ledger-postgres-assertions.sql

id="00000000-0000-4000-8000-000000000003"
claim_sql="SELECT coalesce(private.claim_notification_delivery('$id')::text,'none');"
(
  psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -Atqc "BEGIN; $claim_sql SELECT pg_sleep(1); COMMIT;" > /tmp/ledger-claim-a.txt
) &
worker_a=$!
sleep 0.15
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -Atqc "$claim_sql" > /tmp/ledger-claim-b.txt &
worker_b=$!
wait "$worker_a"
wait "$worker_b"

a="$(tr -d '[:space:]' < /tmp/ledger-claim-a.txt)"
b="$(tr -d '[:space:]' < /tmp/ledger-claim-b.txt)"
wins=0
[[ "$a" != "none" && -n "$a" ]] && wins=$((wins + 1))
[[ "$b" != "none" && -n "$b" ]] && wins=$((wins + 1))
[[ "$wins" -eq 1 ]] || { echo "Expected exactly one concurrent claim; got A='$a' B='$b'"; exit 1; }
echo "CONCURRENT_CLAIM_OK winner_count=$wins"
