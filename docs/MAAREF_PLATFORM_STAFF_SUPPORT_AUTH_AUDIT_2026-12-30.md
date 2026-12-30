# Maaref Platform Staff & Support Authorization Audit — 2026-12-30

## Scope and safety
Read-only inspection of the live Supabase catalog for project `llkxjglbxxsrhagjfhqx`, plus source review of the staff-permissions UI branch `fix/maaref-staff-permissions-ui-safe-20261230`. No user rows, emails, phone numbers, or customer content were retrieved for this audit. No production DDL/DML, migration, secret, deployment, or permission changes were performed.

## Live catalog facts

### Platform staff
- `public.platform_admin_staff` exists with columns for user ID, permission array, active state, grantor, grant/update timestamps, and support department scope.
- RLS is enabled on this table (catalog inspection). The policy inventory returned no direct authenticated policies for this table; direct table access is revoked in the reviewed migration source. Confirm effective grants separately before any release.
- `private.has_platform_permission(text)` and `private.is_platform_admin()` are SECURITY DEFINER routines with an empty search_path in the live catalog. Anonymous execution is false.
- `public.admin_list_platform_staff()` and `public.admin_set_platform_staff(uuid,text[],boolean)` are SECURITY DEFINER and have an empty search_path in the live catalog. Their bodies enforce platform-owner checks. The setter rejects management of platform owners, rejects duplicate/unsupported permissions, and writes a platform staff audit event.
- `public.get_my_platform_staff_access()` is SECURITY DEFINER with an empty search_path and returns owner/staff/inactive/pending access state with a permission list.
- The live setter's allowed list includes operational keys beyond the original migration's initial set (including transport, city, courier, support, and safety permissions). UI source deliberately displays a warning and omits those higher-risk checkboxes until each operation is wired to server-side authorization and rejection tests. This is a sensible fail-closed UI posture; it is not proof that every downstream page/API enforces every permission.

### Support authorization
- Live commercial support objects exist: `commercial.support_staff`, `commercial.support_cases`, `commercial.support_case_audit`, plus support messages/notifications and support-assist objects.
- `commercial.support_staff` supports support level, active state, scope type/ID, and capability arrays. `commercial_owner_set_support_staff` is SECURITY DEFINER with empty search_path and requires platform-owner authorization; it validates scope and capability names and writes to the commercial audit log.
- `commercial_support_assign_case` locks the target case row, checks assignment capability and case scope, validates that the assignee is active and within the case's tenant/reseller scope, and records assignment history/audit.
- RLS policy inventory shows direct authenticated access is denied for core support case/message/history tables by explicit no-direct-access policies. Customer-owned bus/courier support read policies are separate.
- Support routines include queue, agent, department, assignment, reply, status, case-context, and quality-metric operations. Their presence alone does not prove complete UI wiring or end-to-end authorization.

## Findings requiring follow-up

1. **Support agent listing contains a hard-coded owner identity predicate.** The live `support_list_agents()` definition has an identity-specific email filter in its owner union branch rather than relying only on the platform-owner table/authorization predicate. This is brittle and should be replaced with a role/table-based check in a reviewed migration, with tests for owner rotation and non-owner denial. No identity value is reproduced here.
2. **One SECURITY DEFINER routine has a broader search_path.** The live `admin_set_platform_staff` has `search_path = public, private, auth`, while the other inspected staff/support SECURITY DEFINER routines use an empty search_path. The function body uses schema-qualified relations, but the setting is inconsistent and should be hardened to an empty search_path with all object references explicitly qualified, then re-tested. This audit does not claim an exploitable path or a demonstrated compromise.
3. **Platform staff UI is intentionally partial.** The reviewed `admin.html` branch provides staff selection, presets, permission checkboxes, activation/deactivation, edit/save via owner-only RPCs, and audit refresh. It explicitly withholds courier, transport, city, support, and safety controls pending backend authorization proof. It does not yet expose the separate commercial support staff scope/capability editor.
4. **Live runtime acceptance remains unproven.** Catalog inspection and source review do not prove actual browser flows for owner login, staff grant/revoke, permission denial, tenant/reseller support scoping, audit event visibility, or UI consistency. Those require isolated authenticated tests and a real preview browser run with recorded evidence.

## Recommended safe sequence
1. Add a reviewed migration candidate to remove the identity-specific owner predicate and normalize SECURITY DEFINER search_path settings; do not apply it to production.
2. Add tests for owner rotation, staff/non-staff denial, inactive staff denial, permission allow/deny, and support scope boundaries (tenant vs reseller vs global).
3. Wire a dedicated commercial support staff management UI only after the tests prove owner-only management and scoped case access.
4. Run the candidate migrations and tests on disposable local Supabase/PostgreSQL; record run IDs and logs. Only then request explicit approval for any production migration or deployment.

## Release status
This is an audit note, not a release approval. Production remains unchanged. PR #124 remains separate and must not be merged or deployed without explicit approval.
