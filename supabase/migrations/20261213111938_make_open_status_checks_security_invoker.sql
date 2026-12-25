
-- Expose only public opening-hour fields for listed businesses, then let
-- the opening-status RPCs execute with caller privileges instead of bypassing RLS.
REVOKE ALL ON TABLE public.organization_operating_hours FROM anon, authenticated;
REVOKE ALL ON TABLE public.restaurant_operating_hours FROM anon, authenticated;

GRANT SELECT (id, organization_id, weekday, opens_at, closes_at, is_closed, timezone)
ON TABLE public.organization_operating_hours TO authenticated;
GRANT SELECT (id, restaurant_organization_id, weekday, opens_at, closes_at, is_closed, timezone)
ON TABLE public.restaurant_operating_hours TO authenticated;

DROP POLICY IF EXISTS organization_hours_public_listed_read ON public.organization_operating_hours;
CREATE POLICY organization_hours_public_listed_read
ON public.organization_operating_hours
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.organizations o
    WHERE o.id = organization_operating_hours.organization_id
      AND o.is_listed = true
  )
);

DROP POLICY IF EXISTS restaurant_hours_public_listed_read ON public.restaurant_operating_hours;
CREATE POLICY restaurant_hours_public_listed_read
ON public.restaurant_operating_hours
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.organizations o
    WHERE o.id = restaurant_operating_hours.restaurant_organization_id
      AND o.is_listed = true
      AND o.account_type = 'restaurant'
  )
);

ALTER FUNCTION public.is_organization_open_now(uuid) SECURITY INVOKER;
ALTER FUNCTION public.is_restaurant_open_now(uuid) SECURITY INVOKER;
