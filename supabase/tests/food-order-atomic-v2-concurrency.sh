#!/usr/bin/env bash
set -euo pipefail
KEY="10000000-0000-4000-8000-000000000007"
CALL="select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false); select set_config('test.delay_order_insert_v2','on',false); select public.create_food_order_atomic_v2('$KEY','11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222','parallel retry','القاهرة','[{\"menu_item_id\":\"55555555-5555-4555-8555-555555555555\",\"quantity\":1,\"variant_name\":\"السعر الأساسي\",\"expected_unit_price\":\"75.00\",\"addons\":[]}]'::jsonb,'عميل اختبار','01000000000','شارع اختبار التزامن',30.0444,31.2357,'القاهرة');"
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGPASSWORD=postgres PGDATABASE=maaref_atomic_v2
psql -XqAt -v ON_ERROR_STOP=1 -c "$CALL" > /tmp/food-order-v2-a.out &
A=$!
psql -XqAt -v ON_ERROR_STOP=1 -c "$CALL" > /tmp/food-order-v2-b.out &
B=$!
wait "$A"
wait "$B"
IDA="$(tail -n 1 /tmp/food-order-v2-a.out)"
IDB="$(tail -n 1 /tmp/food-order-v2-b.out)"
test -n "$IDA"
test "$IDA" = "$IDB"
KEY_COUNT="$(psql -XqAt -v ON_ERROR_STOP=1 -c "select count(*) from public.food_order_submission_keys_v2 where submission_key='$KEY';")"
test "$KEY_COUNT" = "1"
PARENT_COUNT="$(psql -XqAt -v ON_ERROR_STOP=1 -c "select count(*) from public.service_requests where id in (select request_id from public.food_order_submission_keys_v2 where submission_key='$KEY');")"
test "$PARENT_COUNT" = "1"
echo "PASS atomic v2 concurrent retries produced one request id: $IDA"
