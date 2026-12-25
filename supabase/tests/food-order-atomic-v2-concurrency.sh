#!/usr/bin/env bash
set -euo pipefail
: "\${DATABASE_URL:?DATABASE_URL is required}"
SQL="select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false); select public.create_food_order_atomic_v2('50000000-0000-4000-8000-000000000099','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo','[{\"menu_item_id\":\"40000000-0000-4000-8000-000000000001\",\"quantity\":1,\"variant_name\":\"Regular\",\"addons\":[\"Tahina\"]}]'::jsonb,'concurrency');"
psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$SQL" > /tmp/order-a.out &
pid_a=$!
psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "$SQL" > /tmp/order-b.out &
pid_b=$!
wait "$pid_a"
wait "$pid_b"
a="$(tail -n 1 /tmp/order-a.out)"
b="$(tail -n 1 /tmp/order-b.out)"
test -n "$a" && test "$a" = "$b"
count="$(psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "select count(*) from private.food_order_mutation_requests where idempotency_key='50000000-0000-4000-8000-000000000099' and food_order_request_id='$a';")"
parents="$(psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "select count(*) from public.service_requests where id='$a' and request_type='food_order';")"
items="$(psql -X -A -t -v ON_ERROR_STOP=1 "$DATABASE_URL" -c "select count(*) from public.restaurant_order_items where request_id='$a';")"
test "$count" = "1" && test "$parents" = "1" && test "$items" = "1"
printf 'concurrent checkout retry: one key, one parent, one item, stable request ID %s\n' "$a"
