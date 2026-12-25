# Production security lint review — 2026-12-25

## Scope and safety
Read-only review of Supabase project `llkxjglbxxsrhagjfhqx` (Maaref production).
No SQL writes, grants, revokes, migrations, Auth settings, or application deployments were performed.
The checkout release flag remains disabled and no production data was modified.

## Current advisor results
- Health checks: complete, no findings at warning severity.
- Security checks: complete; findings include 4 functions executable by `anon` while marked SECURITY DEFINER, 303 SECURITY DEFINER functions executable by `authenticated`, and leaked-password protection disabled.
- Performance checks: 24 tables/actions flagged for multiple permissive RLS policies.

## Anonymous SECURITY DEFINER functions inspected
The four functions are:
1. `public.admin_list_notification_batches()`
2. `public.admin_search_notification_recipients(text)`
3. `public.admin_send_platform_notification(text, uuid, text, text, text, text, text[])`
4. `public.commercial_public_tenant_storefront(text, text)`

All four currently have EXECUTE granted to `anon` and `authenticated`.
The first three functions contain an internal call to `private.has_platform_permission('reports.read')`. That helper checks platform-admin status or an active staff permission. This is a defense layer, but the anonymous EXECUTE grant is unnecessary and should be removed after compatibility review.
The notification-send RPC currently uses `reports.read` as its authorization requirement. This is broader than the action name implies and should be reviewed; do not silently change it without confirming the platform permission catalog and staff workflow.

The storefront RPC is intentionally public-facing. Its body requires exactly one slug or verified host, a public-enabled tenant brand, active tenant status, a live digital-menu/core license and entitlement, and listed restaurants with available menu items. Keep public access only if this remains the intended public storefront contract.

## Recommended staged remediation (proposal only)
1. Revoke EXECUTE on the three admin notification RPCs from `anon`, retaining the intended `authenticated` grant. Verify the exact function signatures before applying.
2. Introduce or confirm a dedicated staff permission for notification recipient search and notification sending. Split read/search and send permissions if the product permission model supports that distinction. Update the owner UI and staff permission management together.
3. Add regression tests proving anonymous calls are denied, signed-in staff without the relevant permission are denied, authorized staff can list/search/send only within the intended scope, and platform admins retain access.
4. Review the 303 authenticated SECURITY DEFINER functions in bounded groups. Do not blanket-revoke; inspect each function's intended caller, internal authorization, search_path, and data scope.
5. Enable leaked-password protection through the supported Supabase Auth configuration after reviewing the user sign-in impact.
6. Consolidate the 24 duplicate permissive RLS-policy findings only after policy truth-table tests prove access behavior is unchanged.

## Release boundary
This document is an audit record and remediation plan only. No production SQL was applied. The owner-console pilot, atomic checkout proposal, and financial idempotency proposals remain unactivated in production.
