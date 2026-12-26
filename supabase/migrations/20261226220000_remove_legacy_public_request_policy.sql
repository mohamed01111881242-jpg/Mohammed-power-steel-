-- Remove the permissive legacy policy. PostgreSQL combines permissive
-- policies with OR, so leaving this PUBLIC policy would bypass the newer
-- provider-only marketplace visibility policy.
DROP POLICY IF EXISTS request_select_public_or_member ON public.service_requests;
