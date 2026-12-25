# SECURITY DEFINER callable-function audit — 2026-12-25

## Scope
Read-only review of the live production catalog. No SQL writes, grants, migrations, or Auth settings were changed.

## Inventory
- 330 SECURITY DEFINER functions exist in the public schema.
- 303 are executable by the authenticated role.
- All 303 authenticated-callable SECURITY DEFINER functions have an explicit function-level search_path setting; catalog check found zero missing settings.
- 252 definitions directly reference auth.uid(); 67 directly reference private.is_platform_admin(); 4 directly reference has_platform_permission(). The counts overlap and are not a proof of authorization by themselves.
- The remaining functions require helper-call review; absence of a literal auth.uid() or is_platform_admin() in a body is not automatically a defect.

## Reviewed helper boundaries
- private.has_org_role(uuid,text[]) is SECURITY DEFINER, empty search_path, and checks membership for auth.uid() against the requested role set.
- private.is_org_member(uuid) is SECURITY DEFINER, empty search_path, and checks membership for auth.uid().
- private.is_platform_admin() is SECURITY DEFINER, empty search_path, and requires both the configured owner email claim and a matching platform_admins row.
- private.has_platform_permission(text) is SECURITY DEFINER, empty search_path, and returns true for platform admins or active platform_admin_staff rows whose permissions array contains the requested key.
- public.admin_check_platform_permission(text) is SECURITY INVOKER and delegates to private.has_platform_permission.

## High-priority least-privilege issue
The three administrative notification RPCs use `private.has_platform_permission('reports.read')`:
- `admin_list_notification_batches()` — read operation; reports.read may be appropriate.
- `admin_search_notification_recipients(text)` — reads personal recipient details; reports.read may be too broad and should be reviewed separately.
- `admin_send_platform_notification(...)` — sends notifications to one user, a sector, or all users, and creates delivery jobs. This is a state-changing/broadcast action, but currently authorizes with the read-only-looking `reports.read` permission.

Because `private.has_platform_permission` accepts an active staff member with the exact key, any future active staff member granted `reports.read` could pass the send RPC's authorization gate. The current production query returned no active staff permission keys, so this is a latent least-privilege risk rather than evidence of current staff misuse.

## Recommended remediation
- Do not grant `reports.read` to staff who should not send broadcasts.
- Before changing the RPC, choose one explicit policy: owner-only send via `private.is_platform_admin()`, or add a dedicated `notifications.manage` permission end-to-end (staff permission catalog, owner UI, tests, and RPC).
- Do not silently substitute a permission key that is not yet implemented in the UI.
- Consider a separate permission for recipient search because it returns email and phone data.
- Preserve authenticated and service_role access only as required by the actual caller model; do not alter ACLs in production as part of this audit.

## Other reviewed patterns
The first 25 alphabetically sampled authenticated-callable functions consistently set an empty search_path and generally enforce platform permission or organization-role checks. Examples include courier operations, bus administration, finance wallet listing, restaurant operations, and organization-scoped delivery status. This is a sample, not a full semantic audit of all 303 functions.

## Outstanding
- Full function-by-function review of all 303 authorization paths remains open.
- Leaked-password protection remains disabled; enable only through a supported Auth settings workflow after reviewing compatibility.
- Anonymous execution remains intentionally needed for the public tenant storefront. The three admin notification RPC anonymous ACL revocations remain proposal-only.

## Follow-up on functions without a direct auth/role token
A targeted catalog scan found only two authenticated-callable SECURITY DEFINER function bodies that did not directly contain the common authorization tokens:
- `commercial_public_tenant_storefront(text,text)`: intentionally public storefront RPC. It validates exactly one slug/verified host, active tenant, public-enabled branding, and public menu visibility constraints. Its anonymous execution is intentional and remains excluded from the admin notification ACL proposal.
- `list_maaref_chat_messages(uuid,timestamptz)`: calls `private.can_access_maaref_conversation(uuid)`. That helper is SECURITY DEFINER with empty search_path and checks that auth.uid() is a conversation participant, or is platform admin for the two platform-managed conversation types.

This targeted scan found no additional authenticated-callable SECURITY DEFINER function lacking an identifiable authorization gate. This is still static catalog analysis, not adversarial runtime testing of every function.
