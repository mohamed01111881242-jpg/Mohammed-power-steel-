-- Disposable contract test for commercial-vs-standalone public menu visibility.
-- This creates synthetic fixtures only; it does not replay or alter Maaref production schema.
\set ON_ERROR_STOP on
BEGIN;

CREATE SCHEMA fixture;
CREATE TABLE fixture.organizations (
  id uuid PRIMARY KEY,
  account_type text NOT NULL,
  is_listed boolean NOT NULL
);
CREATE TABLE fixture.restaurant_menu_items (
  id uuid PRIMARY KEY,
  organization_id uuid NOT NULL REFERENCES fixture.organizations(id),
  is_available boolean NOT NULL,
  name text NOT NULL
);
CREATE TABLE fixture.business_tenants (id uuid PRIMARY KEY, status text NOT NULL);
CREATE TABLE fixture.tenant_branding (tenant_id uuid PRIMARY KEY, public_enabled boolean NOT NULL);
CREATE TABLE fixture.tenant_organization_links (
  tenant_id uuid NOT NULL,
  organization_id uuid NOT NULL,
  unit_type text NOT NULL,
  status text NOT NULL
);
CREATE TABLE fixture.tenant_branches (
  tenant_id uuid NOT NULL,
  brand_organization_id uuid NOT NULL,
  branch_organization_id uuid NOT NULL,
  branch_status text NOT NULL
);
CREATE TABLE fixture.products (id uuid PRIMARY KEY, code text NOT NULL, lifecycle_status text NOT NULL);
CREATE TABLE fixture.tenant_licenses (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL,
  product_id uuid NOT NULL,
  status text NOT NULL,
  starts_at timestamptz,
  ends_at timestamptz,
  grace_ends_at timestamptz
);
CREATE TABLE fixture.license_entitlements (
  license_id uuid NOT NULL,
  entitlement_key text NOT NULL,
  entitlement_value jsonb NOT NULL
);

CREATE OR REPLACE FUNCTION fixture.can_public_read_restaurant(p_org_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $fn$
  SELECT CASE
    WHEN NOT EXISTS (
      SELECT 1 FROM fixture.tenant_organization_links x
      WHERE x.organization_id = p_org_id
      UNION ALL
      SELECT 1 FROM fixture.tenant_branches br
      WHERE br.branch_organization_id = p_org_id
         OR br.brand_organization_id = p_org_id
    )
    THEN EXISTS (
      SELECT 1 FROM fixture.organizations o
      WHERE o.id = p_org_id
        AND o.account_type = 'restaurant'
        AND o.is_listed = true
    )
    ELSE EXISTS (
      SELECT 1
      FROM fixture.organizations o
      JOIN (
        SELECT x.tenant_id
        FROM fixture.tenant_organization_links x
        WHERE x.organization_id = p_org_id
          AND x.unit_type = 'restaurant'
          AND x.status = 'active'
        UNION
        SELECT br.tenant_id
        FROM fixture.tenant_branches br
        WHERE br.branch_organization_id = p_org_id
          AND br.branch_status = 'active'
      ) eligible_relationship ON true
      JOIN fixture.business_tenants t
        ON t.id = eligible_relationship.tenant_id
       AND t.status = 'active'
      JOIN fixture.tenant_branding b
        ON b.tenant_id = t.id
       AND b.public_enabled = true
      WHERE o.id = p_org_id
        AND o.account_type = 'restaurant'
        AND o.is_listed = true
        AND EXISTS (
          SELECT 1
          FROM fixture.tenant_licenses l
          JOIN fixture.products p ON p.id = l.product_id
          JOIN fixture.license_entitlements le ON le.license_id = l.id
          WHERE l.tenant_id = t.id
            AND p.code IN ('maaref_core', 'digital_menu')
            AND p.lifecycle_status IN ('pilot', 'available')
            AND l.status IN ('trialing', 'active', 'grace')
            AND (l.starts_at IS NULL OR l.starts_at <= now())
            AND (
              l.ends_at IS NULL OR l.ends_at > now()
              OR (l.status = 'grace' AND l.grace_ends_at > now())
            )
            AND (l.grace_ends_at IS NULL OR l.grace_ends_at > now())
            AND le.entitlement_key = 'restaurants.max'
            AND CASE
              WHEN jsonb_typeof(le.entitlement_value) = 'number'
              THEN (le.entitlement_value #>> '{}')::integer
              ELSE 0
            END > 0
        )
    )
  END;
$fn$;

CREATE OR REPLACE FUNCTION fixture.debug_tenant_status(p_org_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $debug$
  SELECT coalesce(string_agg(x.tenant_id::text || ':' || t.status, ',' ORDER BY x.tenant_id::text), 'NO LINK')
  FROM fixture.tenant_organization_links x
  JOIN fixture.business_tenants t ON t.id=x.tenant_id
  WHERE x.organization_id=p_org_id;
$debug$;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
END
$roles$;

ALTER TABLE fixture.restaurant_menu_items ENABLE ROW LEVEL SECURITY;
CREATE POLICY public_menu_read
ON fixture.restaurant_menu_items
FOR SELECT TO anon
USING (
  is_available = true
  AND fixture.can_public_read_restaurant(organization_id)
);

GRANT USAGE ON SCHEMA fixture TO anon;
GRANT SELECT ON fixture.restaurant_menu_items TO anon;
GRANT EXECUTE ON FUNCTION fixture.can_public_read_restaurant(uuid) TO anon;
GRANT EXECUTE ON FUNCTION fixture.debug_tenant_status(uuid) TO anon;

-- Deterministic synthetic fixtures.
INSERT INTO fixture.products VALUES
('90000000-0000-0000-0000-000000000001','digital_menu','available');
INSERT INTO fixture.organizations VALUES
('10000000-0000-0000-0000-000000000001','restaurant',true),  -- standalone listed
('10000000-0000-0000-0000-000000000002','restaurant',false), -- standalone unlisted
('10000000-0000-0000-0000-000000000003','restaurant',true),  -- active tenant link
('10000000-0000-0000-0000-000000000004','restaurant',true),  -- unpublished tenant
('10000000-0000-0000-0000-000000000005','restaurant',true),  -- expired license
('10000000-0000-0000-0000-000000000006','restaurant',true),  -- suspended tenant
('10000000-0000-0000-0000-000000000007','restaurant',true),  -- inactive link
('10000000-0000-0000-0000-000000000008','restaurant',true),  -- inactive branch
('10000000-0000-0000-0000-000000000009','restaurant',true),  -- unavailable item
('10000000-0000-0000-0000-000000000010','restaurant',true);  -- one valid + one inactive tenant

INSERT INTO fixture.restaurant_menu_items VALUES
('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',true,'standalone'),
('20000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002',true,'unlisted'),
('20000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000003',true,'active'),
('20000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000004',true,'unpublished'),
('20000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000005',true,'expired'),
('20000000-0000-0000-0000-000000000006','10000000-0000-0000-0000-000000000006',true,'suspended'),
('20000000-0000-0000-0000-000000000007','10000000-0000-0000-0000-000000000007',true,'inactive-link'),
('20000000-0000-0000-0000-000000000008','10000000-0000-0000-0000-000000000008',true,'inactive-branch'),
('20000000-0000-0000-0000-000000000009','10000000-0000-0000-0000-000000000009',false,'unavailable'),
('20000000-0000-0000-0000-000000000010','10000000-0000-0000-0000-000000000010',true,'multiple-tenants');

INSERT INTO fixture.business_tenants VALUES
('30000000-0000-0000-0000-000000000003','active'),
('30000000-0000-0000-0000-000000000004','active'),
('30000000-0000-0000-0000-000000000005','active'),
('30000000-0000-0000-0000-000000000006','suspended'),
('30000000-0000-0000-0000-000000000007','active'),
('30000000-0000-0000-0000-000000000008','active'),
('30000000-0000-0000-0000-000000000010','active'),
('30000000-0000-0000-0000-000000000011','suspended');

INSERT INTO fixture.tenant_branding VALUES
('30000000-0000-0000-0000-000000000003',true),
('30000000-0000-0000-0000-000000000004',false),
('30000000-0000-0000-0000-000000000005',true),
('30000000-0000-0000-0000-000000000006',true),
('30000000-0000-0000-0000-000000000007',true),
('30000000-0000-0000-0000-000000000008',true),
('30000000-0000-0000-0000-000000000010',true),
('30000000-0000-0000-0000-000000000011',true);

INSERT INTO fixture.tenant_organization_links VALUES
('30000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000003','restaurant','active'),
('30000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000004','restaurant','active'),
('30000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000005','restaurant','active'),
('30000000-0000-0000-0000-000000000007','10000000-0000-0000-0000-000000000007','restaurant','archived'),
('30000000-0000-0000-0000-000000000010','10000000-0000-0000-0000-000000000010','restaurant','active'),
('30000000-0000-0000-0000-000000000011','10000000-0000-0000-0000-000000000010','restaurant','suspended');

INSERT INTO fixture.tenant_branches VALUES
('30000000-0000-0000-0000-000000000008','10000000-0000-0000-0000-000000000008','10000000-0000-0000-0000-000000000008','archived');

INSERT INTO fixture.tenant_licenses VALUES
('40000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000003','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000004','30000000-0000-0000-0000-000000000004','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000005','30000000-0000-0000-0000-000000000005','90000000-0000-0000-0000-000000000001','expired',now()-interval '60 days',now()-interval '30 days',null),
('40000000-0000-0000-0000-000000000006','30000000-0000-0000-0000-000000000006','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000007','30000000-0000-0000-0000-000000000007','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000008','30000000-0000-0000-0000-000000000008','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000010','30000000-0000-0000-0000-000000000010','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null),
('40000000-0000-0000-0000-000000000011','30000000-0000-0000-0000-000000000011','90000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '30 days',null);

INSERT INTO fixture.license_entitlements
SELECT id,'restaurants.max','2'::jsonb FROM fixture.tenant_licenses;

SET LOCAL ROLE anon;
DO $assert$
DECLARE got integer;
BEGIN
  SELECT count(*) INTO got FROM fixture.restaurant_menu_items;
  IF got <> 3 THEN
    RAISE EXCEPTION 'Expected exactly 3 public items; got %, visible names: %, suspended-org helper: %, linked tenant: %', got, (SELECT string_agg(name, ', ' ORDER BY name) FROM fixture.restaurant_menu_items), fixture.can_public_read_restaurant('10000000-0000-0000-0000-000000000006'), fixture.debug_tenant_status('10000000-0000-0000-0000-000000000006');
  END IF;
  IF EXISTS (SELECT 1 FROM fixture.restaurant_menu_items WHERE name IN
    ('unlisted','unpublished','expired','suspended','inactive-link','inactive-branch','unavailable')) THEN
    RAISE EXCEPTION 'A denied menu item was visible to anon';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM fixture.restaurant_menu_items WHERE name='standalone')
     OR NOT EXISTS (SELECT 1 FROM fixture.restaurant_menu_items WHERE name='active')
     OR NOT EXISTS (SELECT 1 FROM fixture.restaurant_menu_items WHERE name='multiple-tenants') THEN
    RAISE EXCEPTION 'An expected public item was hidden';
  END IF;
END
$assert$;
RESET ROLE;

ROLLBACK;
