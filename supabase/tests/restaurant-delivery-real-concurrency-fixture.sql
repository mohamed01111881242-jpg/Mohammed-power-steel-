-- Make pgcrypto's random-byte helper resolvable by the legacy membership-code
-- trigger in this disposable database. Supabase may install pgcrypto in the
-- extensions schema while that trigger calls gen_random_bytes() unqualified.
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;
DO $pgcrypto_compat$
BEGIN
  IF to_regprocedure('public.gen_random_bytes(integer)') IS NULL
     AND to_regprocedure('extensions.gen_random_bytes(integer)') IS NOT NULL THEN
    EXECUTE $ddl$
      CREATE FUNCTION public.gen_random_bytes(integer)
      RETURNS bytea
      LANGUAGE sql VOLATILE STRICT
      SET search_path = ''
      AS 'SELECT extensions.gen_random_bytes($1)'
    $ddl$;
  END IF;
END
$pgcrypto_compat$;

-- Disposable-only fixture for the real restaurant delivery response RPC.
-- The caller must use the local Supabase PostgreSQL database, never production.
\set ON_ERROR_STOP on

INSERT INTO auth.users(id)
VALUES
 ('91000000-0000-4000-8000-000000000001'),
 ('91000000-0000-4000-8000-000000000002')
ON CONFLICT (id) DO NOTHING;

-- Organization creation hooks derive created_by from auth.uid(); establish
-- the fixture owner context before inserting the disposable organizations.
SELECT set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',false);

INSERT INTO public.organizations(id,name,account_type,created_by,is_listed,city)
VALUES
 ('92000000-0000-4000-8000-000000000001','Concurrency Fixture Restaurant','restaurant','91000000-0000-4000-8000-000000000001',true,'القاهرة'),
 ('92000000-0000-4000-8000-000000000002','Concurrency Fixture Delivery A','delivery_company','91000000-0000-4000-8000-000000000001',true,'القاهرة'),
 ('92000000-0000-4000-8000-000000000003','Concurrency Fixture Delivery B','delivery_company','91000000-0000-4000-8000-000000000002',true,'القاهرة')
ON CONFLICT (id) DO NOTHING;

-- Fixture setup runs as the local postgres owner. Clear the end-user JWT so
-- the subscription quota trigger treats these seed memberships as trusted setup;
-- the concurrent RPC sessions below establish each real company user's JWT.
SELECT set_config('request.jwt.claim.sub','',false);

INSERT INTO public.memberships(organization_id,user_id,member_role)
VALUES
 ('92000000-0000-4000-8000-000000000002','91000000-0000-4000-8000-000000000001','manager'),
 ('92000000-0000-4000-8000-000000000003','91000000-0000-4000-8000-000000000002','manager')
ON CONFLICT DO NOTHING;

INSERT INTO public.service_requests(
 id,organization_id,created_by,request_type,title,details,city,status,is_public
)
VALUES (
 '93000000-0000-4000-8000-000000000001',
 '92000000-0000-4000-8000-000000000001',
 '91000000-0000-4000-8000-000000000001',
 'delivery','طلب توصيل خارجي: اختبار التزامن','Disposable concurrent partner response test',
 'القاهرة','open',false
)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.delivery_coverage_areas(organization_id,city,is_active)
VALUES
 ('92000000-0000-4000-8000-000000000002','القاهرة',true),
 ('92000000-0000-4000-8000-000000000003','القاهرة',true)
ON CONFLICT DO NOTHING;

INSERT INTO public.restaurant_external_delivery_dispatch(
 delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status
)
VALUES
 ('93000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000002',1,'pending'),
 ('93000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000003',2,'pending')
ON CONFLICT (delivery_request_id,delivery_organization_id) DO UPDATE
SET partner_priority=excluded.partner_priority,status='pending',
    turn_started_at=NULL,response_deadline_at=NULL,
    responded_by=NULL,responded_at=NULL,response_notes=NULL,offer_id=NULL;

-- Clear any pre-existing active courier assignment for this disposable request.
DELETE FROM public.delivery_courier_assignments
WHERE delivery_request_id='93000000-0000-4000-8000-000000000001';
DELETE FROM public.platform_delivery_assignments
WHERE delivery_request_id='93000000-0000-4000-8000-000000000001';
