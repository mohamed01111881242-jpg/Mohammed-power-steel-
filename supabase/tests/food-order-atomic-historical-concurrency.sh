#!/usr/bin/env bash
set -euo pipefail
KEY="10000000-0000-4000-8000-000000000005"
CALL="select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false); select set_config('test.delay_order_insert','on',false); select public.create_food_order_atomic('$KEY','11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222','concurrent replay','القاهرة','[{\"menu_item_id\":\"44444444-4444-4444-8444-444444444444\",\"quantity\":1,\"variant_name\":\"السعر الأساسي\",\"expected_unit_price\":\"75.00\",\"addons\":[]}]'::jsonb,'عميل اختبار','01000000000','شارع الاختبار، عمارة 5',30.0444,31.2357,'القاهرة');"
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGPASSWORD=postgres PGDATABASE=maaref_atomic_replay
psql -XqAt -v ON_ERROR_STOP=1 -c "select set_config('test.delay_order_insert','on',false);" >/dev/null
psql -XqAt -v ON_ERROR_STOP=1 -c "$CALL" > /tmp/food-order-concurrent-a.out &
A=$!
psql -XqAt -v ON_ERROR_STOP=1 -c "$CALL" > /tmp/food-order-concurrent-b.out &
B=$!
wait "$A"
wait "$B"
IDA="$(tail -n 1 /tmp/food-order-concurrent-a.out)"
IDB="$(tail -n 1 /tmp/food-order-concurrent-b.out)"
test -n "$IDA"
test "$IDA" = "$IDB"
COUNT="$(psql -XqAt -v ON_ERROR_STOP=1 -c "select count(*) from public.food_order_submission_keys where submission_key='$KEY';")"
test "$COUNT" = "1"
REQUEST_COUNT="$(psql -XqAt -v ON_ERROR_STOP=1 -c "select count(*) from public.service_requests where id in (select request_id from public.food_order_submission_keys where submission_key='$KEY');")"
test "$REQUEST_COUNT" = "1"
echo "PASS concurrent same-key requests serialized to one request id: $IDA"
