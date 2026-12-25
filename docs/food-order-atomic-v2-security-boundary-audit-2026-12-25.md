# Food order atomic v2 — security boundary audit

Date: 2026-12-25

## Confirmed CI result

Workflow run 51700008426 completed successfully. It ran the checkout static safety test, disposable PostgreSQL fixture, production request-trigger dependency closure, proposal application, authenticated-role regression tests, anonymous-role denial, and concurrent same-key checkout tests.

This is evidence for the modeled disposable fixture only; it is not a production migration or live customer checkout certification.

## Live database facts (read-only)

- The relevant live tables `service_requests`, `restaurant_order_items`, `delivery_handoff_details`, `restaurant_menu_items`, `organizations`, and `memberships` are owned by `postgres`.
- RLS is enabled on all six tables; FORCE ROW LEVEL SECURITY is false.
- `authenticated` has INSERT/SELECT grants on `service_requests` and `restaurant_order_items`; it has no INSERT/SELECT grants on `delivery_handoff_details`.
- `anon` has an INSERT grant on `restaurant_order_items`, but no matching INSERT policy. It has no INSERT grant on the other inspected order tables.
- Existing request, item, membership and menu policies were inspected read-only. The atomic proposal explicitly revokes EXECUTE from PUBLIC and anon and grants it only to authenticated.
- Existing request-trigger functions inspected for quota, matching-provider notifications, targeted restaurant notifications, notification queuing, and timeline capture are owned by postgres and SECURITY DEFINER with empty search_path. `platform_feature_is_enabled(text)` is not SECURITY DEFINER and also has empty search_path.

## Important fixture limitation

The disposable fixture executes the RPC as role `authenticated`, and verifies `auth.uid()` simulation and function ACLs. However, the current fixture does not recreate the complete live RLS policy set on all represented tables. The RPC itself is SECURITY DEFINER and the live tables are owned by postgres with FORCE RLS disabled, so its owner context bypasses ordinary RLS. The test therefore does not prove policy evaluation inside the function; authorization must be enforced explicitly by the RPC and verified by regression tests.

Before release, extend the disposable fixture with the exact inspected RLS enablement, policies, grants, and role behavior, and add direct-table denial tests. Do not enable FORCE RLS as a shortcut: that would differ from the inspected live schema.

## Release blockers that remain

1. Reconcile and test the RPC owner and EXECUTE ACL after migration in a disposable clone created using the same migration role as production.
2. Add commercial tenant/license/entitlement checks to the checkout release gate. The current proposal checks customer membership, restaurant listing, and the platform delivery feature, but does not itself prove commercial tenant activation, license state, branch entitlement, or `tenant.manage_restaurants`.
3. Preserve the current fail-closed client behavior until exact-schema/RLS replay and authorization review pass.
4. Keep the migration proposal unapplied to production. No production writes, feature enablement, deployment, or main merge are authorized by this audit.

## Next verification batch

- Restore exact live definitions for the RLS policies and grants from migrations/catalog.
- Build a disposable role test covering anon, authenticated non-member, customer member, restaurant member, and platform admin.
- Verify direct INSERT denial for handoff details and item rows under live-equivalent grants/policies.
- Verify the SECURITY DEFINER owner and effective privileges after applying the migration as the intended deploy role.
- Add tenant/license/branch entitlement assertions before considering any commercial checkout enablement.
