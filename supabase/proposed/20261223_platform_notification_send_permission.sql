-- PROPOSAL ONLY — do not apply to production before isolated replay and review.
-- Adds a least-privilege permission for sending platform notifications.
BEGIN;

ALTER TABLE public.platform_admin_staff
  DROP CONSTRAINT IF EXISTS platform_admin_staff_permissions_allowed;

ALTER TABLE public.platform_admin_staff
  ADD CONSTRAINT platform_admin_staff_permissions_allowed CHECK (
    permissions <@ ARRAY[
      'users.read','users.review',
      'organizations.read','organizations.moderate',
      'requests.read','requests.review',
      'subscriptions.read','subscriptions.manage',
      'finance.read','finance.manage',
      'delivery.read','delivery.manage',
      'ai.read','ai.manage',
      'reports.read','notifications.send','settings.read'
    ]::text[]
  );

DO $patch$
DECLARE
  v_definition text;
  v_patched text;
BEGIN
  SELECT pg_get_functiondef('public.admin_set_platform_staff(uuid,text[],boolean)'::regprocedure)
    INTO v_definition;
  v_patched := replace(
    v_definition,
    '''reports.read'',''settings.read''',
    '''reports.read'',''notifications.send'',''settings.read'''
  );
  IF v_patched = v_definition THEN
    RAISE EXCEPTION 'Could not add notifications.send to admin_set_platform_staff allowlist';
  END IF;
  EXECUTE v_patched;

  SELECT pg_get_functiondef('public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])'::regprocedure)
    INTO v_definition;
  v_patched := replace(
    v_definition,
    'private.has_platform_permission(''reports.read'')',
    'private.has_platform_permission(''notifications.send'')'
  );
  IF v_patched = v_definition THEN
    RAISE EXCEPTION 'Could not replace reports.read guard on admin_send_platform_notification';
  END IF;
  EXECUTE v_patched;
END
$patch$;

COMMIT;

-- The matching owner UI checkbox and notification_sender preset are in admin.html.
-- This migration deliberately does not change function EXECUTE grants; the separate
-- anon ACL hardening proposal removes anonymous access to admin notification RPCs.
-- Platform owners remain authorized through private.has_platform_permission().
