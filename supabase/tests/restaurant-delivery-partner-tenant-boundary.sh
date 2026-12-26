#!/usr/bin/env bash
set -euo pipefail
: "${SUPABASE_DB_CONTAINER:=supabase_db_maarefledger}"
PSQL=(docker exec -i "$SUPABASE_DB_CONTAINER" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"${PSQL[@]}" -f - < "$SCRIPT_DIR/restaurant-delivery-real-concurrency-fixture.sql"

"${PSQL[@]}" -c "
DO \$tenant_boundary\$
BEGIN
  -- User A manages company A only; attempting to respond for company B must fail.
  PERFORM set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',false);
  BEGIN
    PERFORM public.respond_external_delivery_request(
      '93000000-0000-4000-8000-000000000001',
      '92000000-0000-4000-8000-000000000003',
      false,'cross-tenant denial test'
    );
    RAISE EXCEPTION 'cross-tenant response unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- The same cross-tenant boundary applies to the partner inbox RPC.
  BEGIN
    PERFORM * FROM public.list_external_delivery_partner_requests_sla(
      '92000000-0000-4000-8000-000000000003'
    );
    RAISE EXCEPTION 'cross-tenant inbox unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- User B manages company B only and cannot act for company A.
  PERFORM set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',false);
  BEGIN
    PERFORM public.respond_external_delivery_request(
      '93000000-0000-4000-8000-000000000001',
      '92000000-0000-4000-8000-000000000002',
      false,'reverse cross-tenant denial test'
    );
    RAISE EXCEPTION 'reverse cross-tenant response unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
\$tenant_boundary\$;
"
echo "tenant isolation passed: neither company manager can read or respond for the other company"
