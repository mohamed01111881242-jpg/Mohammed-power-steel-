-- Synthetic integration of the proposed policy using the production schema names.
-- This is disposable PostgreSQL only; no Supabase connection or production data.
\set ON_ERROR_STOP on
BEGIN;

CREATE SCHEMA commercial;
CREATE TABLE public.organizations (
  id uuid PRIMARY KEY,
  account_type text NOT NULL,
  is_listed boolean NOT NULL
);
CREATE TABLE public.restaurant_menu_items (
  id uuid PRIMARY KEY,
  organization_id uuid NOT NULL REFERENCES public.organizations(id),
  is_available boolean NOT NULL,
  name text NOT NULL
);
CREATE TABLE commercial.business_tenants (id uuid PRIMARY KEY, status text NOT NULL);
CREATE TABLE commercial.tenant_branding (tenant_id uuid PRIMARY KEY, public_enabled boolean NOT NULL);
CREATE TABLE commercial.tenant_organization_links (
  tenant_id uuid NOT NULL,
  organization_id uuid NOT NULL,
  unit_type text NOT NULL,
  status text NOT NULL
);
CREATE TABLE commercial.tenant_branches (
  tenant_id uuid NOT NULL,
  brand_organization_id uuid NOT NULL,
  branch_organization_id uuid NOT NULL,
  branch_status text NOT NULL
);
CREATE TABLE commercial.products (id uuid PRIMARY KEY, code text NOT NULL, lifecycle_status text NOT NULL);
CREATE TABLE commercial.tenant_licenses (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL,
  product_id uuid NOT NULL,
  status text NOT NULL,
  starts_at timestamptz,
  ends_at timestamptz,
  grace_ends_at timestamptz
);
CREATE TABLE commercial.license_entitlements (
  license_id uuid NOT NULL,
  entitlement_key text NOT NULL,
  entitlement_value jsonb NOT NULL
);

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
END
$roles$;

ALTER TABLE public.restaurant_menu_items ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Restaurant managers manage menu" ON public.restaurant_menu_items
  FOR ALL TO authenticated USING (true) WITH CHECK (true);
GRANT SELECT ON public.restaurant_menu_items TO anon;

\ir ../proposed/20261223_digital_menu_public_access_split.sql

INSERT INTO commercial.products VALUES
('90000000-0000-0000-0000-000000000001','digital_menu','available');
INSERT INTO public.organizations VALUES
('10000000-0000-0000-0000-000000000001','restaurant',true),
('10000000-0000-0000-0000-000000000002','restaurant',false),
('10000000-0000-0000-0000-000000000003','company',false),
('10000000-0000-0000-0000-000000000004','company',false),
('10000000-0000-0000-0000-000000000005','company',false),
('10000000-0000-0000-0000-000000000006','company',false),
('10000000-0000-0000-0000-000000000007','company',false),
('10000000-0000-0000-0000-000000000008','company',false),
('10000000-0000-0000-0000-000000000009','company',false),
('10000000-0000-0000-0000-000000000010','company',false),
('10000000-0000-0000-0000-000000000011','company',false),
('10000000-0000-0000-0000-000000000012','company',false),
('10000000-0000-0000-0000-000000000013','company',false);

INSERT INTO public.restaurant_menu_items VALUES
('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',true,'standalone'),
('20000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002',true,'unlisted'),
('20000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000003',true,'active'),
('20000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000004',true,'unpublished'),
('20000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000005',true,'expired'),
('20000000-0000-0000-0000-000000000006','10000000-0000-0000-0000-000000000006',true,'suspended'),
('20000000-0000-0000-0000-000000000007','10000000-0000-0000-0000-000000000007',true,'inactive-link'),
('20000000-0000-0000-0000-000000000008','10000000-0000-0000-0000-000000000008',true,'inactive-branch'),
('20000000-0000-0000-0000-000000000009','10000000-0000-0000-0000-000000000009',false,'unavailable'),
('20000000-0000-0000-0000-000000000010','10000000-0000-0000-0000-000000000010',true,'multiple-tenants'),
('20000000-0000-0000-0000-000000000011','10000000-0000-0000-0000-000000000011',true,'active-branch'),
('20000000-0000-0000-0000-000000000013','10000000-0000-0000-0000-000000000013',true,'orphan-branch');

INSERT INTO commercial.business_tenants VALUES
('30000000-0000-0000-0000-000000000003','active'),
('30000000-0000-0000-0000-000000000004','active'),
('30000000-0000-0000-0000-000000000005','active'),
('30000000-0000-0000-0000-000000000006','suspended'),
('30000000-0000-0000-0000-000000000007','active'),
('30000000-0000-0000-0000-000000000008','active'),
('30000000-0000-0000-0000-000000000010','active'),
('30000000-0000-0000-0000-000000000011','suspended'),
('30000000-0000-0000-0000-000000000012','active'),
('30000000-0000-0000-0000-000000000013','active');

INSERT INTO commercial.tenant_branding VALUES
('30000000-0000-0000-0000-000000000003',true),
('30000000-0000-0000-0000-000000000004',false),
('30000000-0000-0000-0000-000000000005',true),
('30000000-0000-0000-0000-000000000006',true),
('30000000-0000-0000-0000-000000000007',true),
('30000000-0000-0000-0000-000000000008',true),
('30000000-0000-0000-0000-000000000010',true),
('30000000-0000-0000-0000-000000000011',true),
('30000000-0000-0000-0000-000000000012',true),
('30000000-0000-0000-0000-000000000013',true);

INSERT INTO commercial.tenant_organization_links VALUES
('30000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000003','restaurant','active'),
('30000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000004','restaurant','active'),
('30000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000005','restaurant','active'),
('30000000-0000-0000-0000-000000000006','10000000-0000-0000-0000-000000000006','restaurant','active'),
('30000000-0000-0000-0000-000000000007','10000000-0000-0000-0000-000000000007','restaurant','archived'),
('30000000-0000-0000-0000-000000000010','10000000-0000-0000-0000-000000000010','restaurant','active'),
('30000000-0000-0000-0000-000000000011','10000000-0000-0000-0000-000000000010','restaurant','suspended'),
('30000000-0000-0000-0000-000000000012','10000000-0000-0000-0000-000000000012','restaurant','active');

INSERT INTO commercial.tenant_branches VALUES
('30000000-0000-0000-0000-000000000008','10000000-0000-0000-0000-000000000008','10000000-0000-0000-0000-000000000008','archived'),
('30000000-0000-0000-0000-000000000012','10000000-0000-0000-0000-000000000012','10000000-0000-0000-0000-000000000011','active'),
('30000000-0000-0000-0000-000000000013','10000000-0000-0000-0000-000000000013','10000000-0000-0000-0000-000000000013','active');

INSERT INTO commercial.tenant_licenses VALUES
('40000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000003','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000004','30000000-0000-0000-0000-000000000004','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000005','30000000-0000-0000-0000-000000000005','90000000-0000-0000-0000-000000000001','expired',now()-interval '60 days',now()-interval '30 days',null),
('40000000-0000-0000-0000-000000000006','30000000-0000-0000-0000-000000000006','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000007','30000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000008','30000000-0000-0000-0000-000000000008','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000010','30000000-0000-0000-0000-000000000010','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000011','30000000-0000-0000-0000-000000000011','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000012','30000000-0000-0000-0000-000000000012','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000013','30000000-0000-0000-0000-000000000013','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null);

INSERT INTO commercial.license_entitlements
SELECT id,'restaurants.max','2'::jsonb FROM commercial.tenant_licenses;

SET LOCAL ROLE anon;
DO $assert$
DECLARE got integer;
BEGIN
  SELECT count(*) INTO got FROM public.restaurant_menu_items;
  IF got <> 4 THEN
    RAISE EXCEPTION 'Expected 4 visible items; got %, names: %', got,
      (SELECT string_agg(name, ', ' ORDER BY name) FROM public.restaurant_menu_items);
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.restaurant_menu_items
    WHERE name IN ('unlisted','unpublished','expired','suspended','inactive-link','inactive-branch','unavailable','orphan-branch')
  ) THEN
    RAISE EXCEPTION 'A denied item was visible';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.restaurant_menu_items WHERE name='standalone')
     OR NOT EXISTS (SELECT 1 FROM public.restaurant_menu_items WHERE name='active')
     OR NOT EXISTS (SELECT 1 FROM public.restaurant_menu_items WHERE name='multiple-tenants')
     OR NOT EXISTS (SELECT 1 FROM public.restaurant_menu_items WHERE name='active-branch') THEN
    RAISE EXCEPTION 'An expected public item was hidden';
  END IF;
END
$assert$;
RESET ROLE;

DO $manager_policy$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname='public' AND tablename='restaurant_menu_items'
      AND policyname='Restaurant managers manage menu' AND cmd='ALL'
  ) THEN
    RAISE EXCEPTION 'Existing restaurant manager policy was not preserved';
  END IF;
END
$manager_policy$;

ROLLBACK;
