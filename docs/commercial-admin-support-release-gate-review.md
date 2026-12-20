# Commercial owner, reseller and support — release gate review

**Date:** 2026-12-20  
**Reviewed branch:** `feature/maaref-commercial-platform`  
**Reviewed HEAD before this report:** `0df4ae9951bc2fe5e6a1b927207f1ebe948d271f`

## Decision

**NOT APPROVED for official production operation yet.** The owner/support and company-support pages are more than static mockups: their JavaScript calls named Supabase RPCs for login, dashboard data, case creation, replies, assignment, status changes, notifications and support-staff administration. However, the branch migrations that define those RPCs are not deployed to the connected production project according to the existing security review, and no isolated migration replay plus SQL assertions has passed. Therefore the pages cannot be certified as a live commercial control plane.

## Verified source observations

1. `commercial-support.js` creates a Supabase client using the public publishable key and calls:
   - `commercial_owner_support_dashboard` with fallback to `commercial_support_dashboard`;
   - `commercial_support_case_thread`, `commercial_support_reply_case`, `commercial_support_assign_case`, `commercial_support_set_case_status`, `commercial_support_request_assist`;
   - owner staff management through `commercial_owner_set_support_staff`.
2. `commercial-company-support.js` calls `commercial_support_my_targets`, `commercial_support_my_cases`, `commercial_support_pending_assist`, `commercial_support_create_case`, `commercial_support_case_thread`, `commercial_support_reply_case`, and `commercial_support_decide_assist`.
3. `supabase/tests/commercial-company-support-desk-checks.sql` contains structural assertions for support RPCs, SECURITY DEFINER/empty search_path, anon/PUBLIC execute revocation, authenticated execute grants, RLS, direct table privilege revocation, internal-note permission, case status capability, owner/admin consent and append-only audit.
4. `docs/commercial-reseller-security-review.md` records that the connected production project had no commercial RLS policies and that the feature-branch commercial migrations were not deployed there. It explicitly says the feature migration chain and runtime reseller isolation tests have not passed.
5. The company-support page itself states that approving an assisted support session records consent and a 30-minute window, but the actual secure assisted-access mechanism still needs completion before it can be activated. Do not market this as working remote access.
6. The owner page's client-side role display is based on whether `commercial_owner_support_dashboard` returns without error. This is presentation logic only; owner authorization must remain enforced by server RPCs. It must not be treated as the security boundary.

## Release blockers

| Gate | Evidence | Result |
|---|---|---|
| Browser UI and Supabase RPC wiring | Source files call Supabase auth and RPC endpoints | Partial — source reviewed, not browser-tested |
| Feature migrations deployed | Security review says not deployed to connected production | FAIL |
| Full isolated migration replay | Latest database workflow history contains failed runs; no successful full replay established | FAIL |
| Support structural SQL assertions | Test file exists, but not executed successfully | NOT RUN / unproven |
| Two-reseller runtime isolation | No two authenticated disposable sessions tested | NOT RUN |
| Support staff scope and capability denial | SQL assertions exist; runtime behavior untested | NOT RUN |
| Company consent / assisted access | Consent workflow exists; secure assisted-access mechanism explicitly incomplete | FAIL for assisted access |
| Real notifications and background delivery | UI loads notification RPCs; delivery/background behavior not verified | NOT RUN |
| Physical Android test | Not applicable to web support page; role APKs require separate device acceptance | NOT RUN |

## Safe next implementation order

1. Repair the disposable database baseline and migration replay without touching production.
2. Run and publish the actual support/reseller SQL assertion output.
3. Create synthetic disposable owner, staff, reseller A/B and tenant A/B identities; test all cross-scope denies and allowed paths with authenticated sessions.
4. Verify notification persistence and delivery, and separately implement/verify secure time-boxed assisted access before exposing that action as operational.
5. Browser-test login, refresh, case create/reply/assign/status, staff scope, owner-only controls and company consent against the disposable backend.
6. Only after all checks pass, prepare a separate production migration and rollout proposal for explicit approval. Do not apply it automatically.

## Scope boundary

This report is documentation only. No production database writes, migrations, grants, RLS policies, RPC changes, tenant creation, public enablement, secrets, or `main` branch changes were made.
