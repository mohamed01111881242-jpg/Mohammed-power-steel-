CREATE OR REPLACE FUNCTION private.can_submit_provider_offer(
  p_request_id uuid,
  p_provider_organization_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT (SELECT auth.uid()) IS NOT NULL
    AND private.is_org_member(p_provider_organization_id)
    AND EXISTS (
      SELECT 1
      FROM public.organizations provider_org
      JOIN public.service_requests request_row
        ON request_row.id = p_request_id
      WHERE provider_org.id = p_provider_organization_id
        AND provider_org.account_type = ANY (ARRAY[
          'company','contractor','workshop','factory','professional',
          'supplier','restaurant','delivery_company'
        ]::text[])
        AND request_row.status = 'open'
        AND request_row.organization_id <> p_provider_organization_id
        AND (
          request_row.targeted_provider_organization_id IS NULL
          OR request_row.targeted_provider_organization_id = p_provider_organization_id
        )
        AND (
          (provider_org.account_type = 'restaurant' AND request_row.request_type = 'food_order')
          OR (provider_org.account_type = 'delivery_company' AND request_row.request_type = 'delivery')
          OR (
            provider_org.account_type NOT IN ('restaurant','delivery_company')
            AND request_row.request_type NOT IN ('food_order','delivery')
          )
        )
    );
$function$;

REVOKE ALL ON FUNCTION private.can_submit_provider_offer(uuid,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.can_submit_provider_offer(uuid,uuid) FROM anon;
GRANT EXECUTE ON FUNCTION private.can_submit_provider_offer(uuid,uuid) TO authenticated;

DROP POLICY IF EXISTS offer_insert_provider_member ON public.offers;
CREATE POLICY offer_insert_provider_member
ON public.offers
FOR INSERT
TO authenticated
WITH CHECK (
  created_by = (SELECT auth.uid())
  AND private.can_submit_provider_offer(request_id, provider_organization_id)
);
