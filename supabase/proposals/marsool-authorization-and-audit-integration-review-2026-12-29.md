# Marsool authorization and audit integration review — 2026-12-29

## Scope
Read-only review of the feature branch:
`feat/automatic-egypt-city-boundaries-2026-12-28`

Reviewed the current branch head:
`1f2ea8093f28eb19761246d77748a6365e5bd556`

No production database, migration execution, main-branch merge, or deployment was performed.

## Replay status
The branch's latest confirmed disposable migration replay is workflow run
`52406873637` (run 568), head commit
`f15dfbf7290fde304939e064710365e34e61fc44`, conclusion `success`.
The current branch head is newer. A branch-filtered Actions listing returned
378 runs, but the newest returned matching run is still the run above; there
is no replay result attached to the current head. Therefore the successful
replay must not be described as validation of the subsequent Marsool design
commits.

## Confirmed authorization model
- `private.is_platform_admin()` is a stable `SECURITY DEFINER` SQL helper
  with empty search_path. It checks whether the authenticated user exists in
  `public.platform_admins`.
- Its execute privilege is granted to authenticated users (and the helper is
  also granted to anon in the original helper migration). The helper returns
  a boolean only; it does not expose the owner table.
- `private.is_org_member(uuid)` and `private.has_org_role(uuid,text[])`
  query `public.memberships` using `auth.uid()`.
- Platform staff permissions are separate from platform-owner identity.
  `admin_check_platform_permission(text)` was changed to SECURITY INVOKER
  and delegates to `private.has_platform_permission(text)`. The exact
  implementation and all grants for that private helper still need a
  complete source trace before Marsool RPCs rely on it.
- The original organization account_type constraint contains
  `company, contractor, workshop, factory, professional, supplier, customer`.
  A later registration RPC explicitly adds `restaurant` and
  `delivery_company`. No new Marsool account_type should be introduced.
- Membership roles are constrained to `owner, admin, manager, staff`.
  A later guard blocks direct identity/role changes except through an
  authorized workflow. Marsool company-courier membership must therefore be
  a separate relation, not a mutation or reinterpretation of general
  memberships.

## Confirmed audit behavior
`public.platform_admin_audit_log` has an actor FK to `auth.users`, action,
entity type/id, JSON details, and timestamp. RLS is enabled. Direct table
privileges are revoked from anon/authenticated and authenticated receives
SELECT only, guarded by `private.is_platform_admin()`. Existing administrative
SECURITY DEFINER RPCs write audit rows from the server-side function body.

Implications for Marsool:
- Do not grant direct INSERT/UPDATE/DELETE on the platform audit table.
- Administrative contract RPCs may append audit entries after checking
  platform-owner authority; company representatives must not write to it.
- Add a separate append-only Marsool domain event history for lifecycle
  events. The platform audit log remains the platform-level administrative
  accountability record.
- Contract review/approval/suspension/termination and policy-version changes
  must be recorded with actor, target organization/contract, previous and
  resulting state, reason, and effective version/date.

## Separation constraints retained
- Marsool companies remain existing `delivery_company` organizations, but
  may operate in Marsool only through a separately approved and active
  Marsool contract.
- General memberships do not grant Marsool operating rights.
- Marsool courier company memberships must reference the Marsool contract.
- The restaurant-direct Maaref courier lane remains separate. Do not reuse
  `platform_courier_profiles`, `platform_delivery_assignments`,
  `platform_courier_wallet_ledger`, `delivery_courier_*`, or
  `delivery_finance_ledger` for Marsool.
- Marsool groups, zones, supervisor assignment, and admin-configured shift
  start remain independent of legacy `courier_zone_groups` and attendance.
- Do not repurpose `service_requests` as Marsool delivery requests.

## Open checks before the first Marsool migration
1. Trace the canonical creation and constraints of `public.platform_admins`
   and the full definition/grants of `private.has_platform_permission`.
2. Inspect every organization/membership insert/update policy and the exact
   grants on the tables, not only the helper functions.
3. Confirm audit table append-only behavior against triggers/ownership and
   all existing writer functions; preserve the current no-direct-write model.
4. Specify the full Marsool table graph, FKs, indexes, RLS, RPC contracts,
   idempotency keys, and concurrency invariants before writing DDL.
5. Add tests for contract isolation, suspended-contract dispatch races,
   revoked courier membership, company-to-company isolation, and preservation
   of active requests/financial balances after contract suspension.
6. Re-run the entire disposable migration replay at the current feature head
   after the Marsool migration and tests exist. Do not run against production.

## Result
This review confirms the intended authorization boundaries and the safe
integration pattern for the audit log. It is not yet sufficient to authorize
a Marsool schema migration: the remaining helper/table source trace and the
Marsool RLS/RPC/test specification are still required.
