-- Allow the unified support desk permissions on platform staff.
-- The support RPCs already check these permission keys; the original staff
-- constraint only allowed the pre-support platform permission set.

alter table public.platform_admin_staff
  drop constraint if exists platform_admin_staff_permissions_allowed;

alter table public.platform_admin_staff
  add constraint platform_admin_staff_permissions_allowed check (
    permissions <@ array[
      'users.read','users.review',
      'organizations.read','organizations.moderate',
      'requests.read','requests.review',
      'subscriptions.read','subscriptions.manage',
      'finance.read','finance.manage',
      'delivery.read','delivery.manage',
      'ai.read','ai.manage',
      'reports.read','settings.read',
      'support.read','support.manage'
    ]::text[]
  );
