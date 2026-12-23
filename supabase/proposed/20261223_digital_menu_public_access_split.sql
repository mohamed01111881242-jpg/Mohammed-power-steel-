-- PROPOSAL ONLY — do not apply to production until exact-schema integration tests pass.
-- Splits public menu reads between standalone restaurants and Maaref-managed tenants.
-- Preserves the existing restaurant-manager ALL policy.

CREATE OR REPLACE FUNCTION public.can_public_read_restaurant_menu(p_organization_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT CASE
    -- A restaurant is standalone only when no commercial tenant link or branch
    -- relation exists, including inactive/archived relations.
    WHEN NOT EXISTS (
      SELECT 1
      FROM commercial.tenant_organization_links x
      WHERE x.organization_id = p_organization_id
      UNION ALL
      SELECT 1
      FROM commercial.tenant_branches br
      WHERE br.branch_organization_id = p_organization_id
         OR br.brand_organization_id = p_organization_id
    )
    THEN EXISTS (
      SELECT 1
      FROM public.organizations o
      WHERE o.id = p_organization_id
        AND o.account_type = 'restaurant'
        AND o.is_listed = true
    )
    ELSE EXISTS (
      SELECT 1
      FROM public.organizations o
      JOIN (
        SELECT x.tenant_id
        FROM commercial.tenant_organization_links x
        WHERE x.organization_id = p_organization_id
          AND x.unit_type = 'restaurant'
          AND x.status = 'active'
        UNION
        SELECT br.tenant_id
        FROM commercial.tenant_branches br
        WHERE br.branch_organization_id = p_organization_id
          AND br.branch_status = 'active'
          AND EXISTS (
            SELECT 1
            FROM commercial.tenant_organization_links brand_link
            WHERE brand_link.tenant_id = br.tenant_id
              AND brand_link.organization_id = br.brand_organization_id
              AND brand_link.unit_type = 'restaurant'
              AND brand_link.status = 'active'
          )
      ) eligible_relationship ON true
      JOIN commercial.business_tenants t
        ON t.id = eligible_relationship.tenant_id
       AND t.status = 'active'
      JOIN commercial.tenant_branding b
        ON b.tenant_id = t.id
       AND b.public_enabled = true
      WHERE o.id = p_organization_id
        AND o.account_type IN ('company', 'restaurant')
        AND EXISTS (
          SELECT 1
          FROM commercial.tenant_licenses l
          JOIN commercial.products p ON p.id = l.product_id
          JOIN commercial.license_entitlements le ON le.license_id = l.id
          WHERE l.tenant_id = t.id
            AND p.code IN ('maaref_core', 'digital_menu')
            AND p.lifecycle_status IN ('pilot', 'available')
            AND l.status IN ('trialing', 'active', 'grace')
            AND (l.starts_at IS NULL OR l.starts_at <= now())
            AND (
              l.ends_at IS NULL
              OR l.ends_at > now()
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
$function$;

-- The helper returns only a boolean; it does not expose tenant or license rows.
REVOKE ALL ON FUNCTION public.can_public_read_restaurant_menu(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_public_read_restaurant_menu(uuid) TO anon, authenticated;

DROP POLICY IF EXISTS "Public can view listed restaurant menus"
  ON public.restaurant_menu_items;

CREATE POLICY "Public can view eligible restaurant menus"
ON public.restaurant_menu_items
FOR SELECT
TO anon, authenticated
USING (
  is_available = true
  AND public.can_public_read_restaurant_menu(organization_id)
);

-- Do not drop or weaken "Restaurant managers manage menu".
-- This proposal does not change INSERT/UPDATE/DELETE grants or manager capabilities.
