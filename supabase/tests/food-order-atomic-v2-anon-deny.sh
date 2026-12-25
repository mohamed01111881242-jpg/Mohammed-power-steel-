#!/usr/bin/env bash
set -euo pipefail
: "\${DATABASE_URL:?DATABASE_URL is required}"
sql="SET ROLE anon; SELECT public.create_food_order_atomic_v2(
 NULL::uuid,NULL::uuid,NULL::uuid,NULL::text,NULL::text,NULL::text,
 NULL::double precision,NULL::double precision,NULL::text,NULL::jsonb,NULL::text
);"
if output="$(psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -c "$sql" 2>&1)"; then
  echo "ERROR: anon unexpectedly executed create_food_order_atomic_v2"
  exit 1
fi
if ! grep -qi "permission denied for function create_food_order_atomic_v2" <<<"$output"; then
  echo "ERROR: anon denial failed for an unexpected reason"
  printf '%s\n' "$output"
  exit 1
fi
echo "PASS: anon role is denied execute on atomic checkout"
