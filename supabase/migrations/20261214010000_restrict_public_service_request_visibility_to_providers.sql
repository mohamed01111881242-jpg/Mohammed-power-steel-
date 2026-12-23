-- Customer-published service requests are not a public customer-facing feed.
-- Only authenticated members of eligible provider organizations can read open public requests.
CREATE OR REPLACE FUNCTION private.can_view_provider_marketplace_request(
  p_request_type text,
  p_targeted_provider_organization_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT (SELECT auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.memberships m
      JOIN public.organizations o ON o.id = m.organization_id
      WHERE m.user_id = (SELECT auth.uid())
        AND o.account_type = ANY (ARRAY[
          'company','contractor','workshop','factory','professional',
          'supplier','restaurant','delivery_company'
        ]::text[])
        AND (
          p_targeted_provider_organization_id IS NULL
          OR p_targeted_provider_organization_id = o.id
        )
        AND (
          (o.account_type = 'restaurant' AND p_request_type = 'food_order')
          OR (o.account_type = 'delivery_company' AND p_request_type = 'delivery')
          OR (
            o.account_type NOT IN ('restaurant','delivery_company')
            AND p_request_type NOT IN ('food_order','delivery')
          )
        )
    );
$function$;

REVOKE ALL ON FUNCTION private.can_view_provider_marketplace_request(text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.can_view_provider_marketplace_request(text,uuid) FROM anon;
GRANT EXECUTE ON FUNCTION private.can_view_provider_marketplace_request(text,uuid) TO authenticated;

DROP POLICY IF EXISTS request_select_public ON public.service_requests;

CREATE POLICY request_select_provider_marketplace
ON public.service_requests
FOR SELECT
TO authenticated
USING (
  is_public = true
  AND status = 'open'
  AND private.can_view_provider_marketplace_request(
    request_type,
    targeted_provider_organization_id
  )
);