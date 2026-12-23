-- PROPOSAL ONLY — no production execution.
-- Remove anonymous EXECUTE from administrative notification RPCs.
-- Keep authenticated and service_role grants unchanged.
-- The public storefront RPC is intentionally excluded.

DO $migration$
BEGIN
  IF to_regprocedure('public.admin_list_notification_batches()') IS NOT NULL THEN
    EXECUTE 'REVOKE EXECUTE ON FUNCTION public.admin_list_notification_batches() FROM anon';
  END IF;

  IF to_regprocedure('public.admin_search_notification_recipients(text)') IS NOT NULL THEN
    EXECUTE 'REVOKE EXECUTE ON FUNCTION public.admin_search_notification_recipients(text) FROM anon';
  END IF;

  IF to_regprocedure('public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])') IS NOT NULL THEN
    EXECUTE 'REVOKE EXECUTE ON FUNCTION public.admin_send_platform_notification(text,uuid,text,text,text,text,text[]) FROM anon';
  END IF;
END;
$migration$;

-- Follow-up required before production:
-- 1. Verify authenticated UI callers for all three RPCs.
-- 2. Add a dedicated notifications.send capability to the platform staff
--    permission constraint and owner-managed permission list.
-- 3. Change admin_send_platform_notification to require notifications.send,
--    not reports.read. Keep platform owner access.
-- 4. Add isolated ACL and permission regression tests.
