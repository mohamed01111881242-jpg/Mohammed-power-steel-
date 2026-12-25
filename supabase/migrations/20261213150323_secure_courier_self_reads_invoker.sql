
-- Limit courier self-service reads to the caller's own organization membership and rows.
GRANT SELECT ON TABLE public.courier_wallet_ledger TO authenticated;
DROP POLICY IF EXISTS courier_wallet_ledger_read_own ON public.courier_wallet_ledger;
CREATE POLICY courier_wallet_ledger_read_own
ON public.courier_wallet_ledger
FOR SELECT TO authenticated
USING (
  courier_user_id = (SELECT auth.uid())
  AND private.is_org_member(organization_id)
);

GRANT SELECT ON TABLE public.courier_operating_hours TO authenticated;
DROP POLICY IF EXISTS courier_operating_hours_read_own ON public.courier_operating_hours;
CREATE POLICY courier_operating_hours_read_own
ON public.courier_operating_hours
FOR SELECT TO authenticated
USING (
  courier_user_id = (SELECT auth.uid())
  AND private.is_org_member(organization_id)
);

ALTER FUNCTION public.get_courier_wallet_summary(uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_courier_weekly_hours(uuid) SECURITY INVOKER;

REVOKE ALL ON FUNCTION public.get_courier_wallet_summary(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_courier_wallet_summary(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.get_courier_weekly_hours(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_courier_weekly_hours(uuid) TO authenticated;
