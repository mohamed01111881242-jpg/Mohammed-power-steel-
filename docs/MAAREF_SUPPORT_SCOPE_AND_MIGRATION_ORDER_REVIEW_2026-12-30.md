# Maaref support scope and migration ordering review — 2026-12-30

## Scope

Read-only inspection of the connected Supabase production catalog and source review on
`fix/maaref-staff-support-auth-hardening-20261230`. No production DDL, DML, migration
ledger changes, deployment, merge, or secret changes were performed.

## Confirmed live catalog observations

- `public.platform_admin_staff` has `permissions`, `is_active`, and
  `support_departments` columns.
- `public.support_cases` stores the ticket department, current assignee, and SLA fields.
- `public.support_case_messages` and `public.support_case_assignment_history` are
  separate message and assignment-history stores.
- `public.support_set_agent_departments(uuid,text[])` is SECURITY DEFINER with an
  empty search_path. It requires `support.manage`, validates the department allowlist,
  permits changes only for active staff with `support.read`, and writes a platform audit
  entry.
- `public.support_claim_case(uuid)` requires `support.manage`; ordinary `support.read`
  agents cannot claim unassigned tickets through this RPC.
- The currently live `public.support_transfer_case(uuid,uuid,text)` definition still
  contains a hard-coded email predicate for platform-owner identity and does not call
  the current department-membership helper for the acting assignee. This is a production
  gap, not a change made by this review.
- The candidate migration
  `20261230160000_enforce_support_department_scope.sql` replaces transfer authorization
  with active department checks for the current agent and target agent, and recognizes
  platform owners through `public.platform_admins`. It has not been applied to production.

## Migration inventory correction

- The branch inventory contained 250 SQL migrations.
- A duplicate 14-digit migration version was found during this review and corrected by
  moving the staff-authorization candidate to
  `20261230235941_harden_platform_staff_authorization.sql`.
- The new candidate is ordered after
  `20261230235930_scope_support_roster_and_case_context.sql` and no longer redefines
  `support_list_agents()`; this avoids overwriting the later department-scoped roster
  implementation.
- The candidate permission allowlist was aligned to the permissions accepted by the
  active staff-table constraint in
  `20261230140000_enable_delegated_support_staff_permissions.sql`.
- A repository-wide static check now rejects duplicate migration version prefixes.

## Test coverage added

- Static regression checks cover active department membership, transfer-target scope,
  supervisor permission, owner-registry identity, roster overlap, related-case context,
  and unique migration versions.
- The CI workflow runs both the staff authorization contract and the support
  department-scope regression test.
- The disposable PostgreSQL job applies only the staff-authorization candidate against
  its isolated harness and checks SECURITY DEFINER configuration and execute grants.
  It is not a full production migration-chain replay.

## Remaining acceptance gates

1. Complete the latest CI run and resolve any failing assertions.
2. Run a disposable integration harness with multiple users, departments, ticket rows,
   and permission changes to prove runtime denial after scope revocation and denial of
   cross-department transfer.
3. Perform authenticated browser acceptance for platform owner, support supervisor,
   and ordinary support agent accounts.
4. Review the full production migration provenance and deployment order before proposing
   any production migration.
5. Keep production unchanged until a separately authorized release decision.
