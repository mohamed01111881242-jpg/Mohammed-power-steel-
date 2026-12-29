# Temporary-courier admin permission remediation

## Scope

This change replaces the three temporary-courier admin RPCs' single hard-coded JWT email check with the delegated platform permission model already used by `private.has_platform_permission(text)`.

It does not grant any staff permissions automatically. An owner must explicitly assign the permissions to a staff account through the existing platform staff management flow.

## Permission boundaries

| RPC | Required permission | Effect |
|---|---|---|
| `admin_list_temp_courier_bookings()` | `couriers.read` | Read-only list of temporary-courier bookings and aggregate open-incident counts |
| `admin_list_temp_courier_incidents()` | `safety.read` | Read-only list of open and under-review incidents |
| `admin_resolve_temp_courier_incident(uuid,text,text)` | `safety.manage` | Resolve or reject an incident and update the related booking state |

The resolution RPC separately requires `finance.manage` only when the selected decision will mutate one or more settlement rows. This keeps incident review and financial authority separate.

## Concurrency and financial integrity

The resolution RPC locks rows in a stable order:

1. Incident row.
2. Related booking row.
3. Affected settlement rows ordered by settlement ID.

For cancellation, the affected settlement set is `pending` or `disputed`; for resume, reject, or complete, it is `disputed`. The RPC checks `finance.manage` only after those settlement rows have been locked, then performs the settlement update in the same transaction. If the caller lacks the financial permission, the exception rolls back the entire resolution operation.

## Security properties

- All three RPCs remain `SECURITY DEFINER` with an empty pinned `search_path`.
- `anon` and `PUBLIC` execution are revoked.
- `authenticated` and `service_role` retain the existing execution contract; authenticated callers must pass the delegated permission checks.
- No staff member is granted permissions by this migration.
- No production migration is applied by this change. It is proposed in PR #57 and must pass the disposable full-chain CI workflow before any release decision.

## Validation

The new disposable SQL test verifies:

- Each RPC exists, remains SECURITY DEFINER, and pins an empty search path.
- Authenticated execution remains available while anon/PUBLIC execution is denied.
- Booking read, incident read, incident resolution, and settlement mutation use separate permission keys.
- The hard-coded owner email is absent from all three RPC definitions.
- Settlement row locks are ordered before the `finance.manage` check.

This structural test is paired with the full disposable migration replay workflow. It does not substitute for a signed-in end-to-end test using separate owner, support, safety, and finance accounts.


## Runtime validation update — 2026-12-29

The disposable full-chain workflow on PR #57 head `b5b14912194ffd9c26e0dba1cf0c45b877ea6437` completed successfully in run [52539148163](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52539148163). In particular, step 37, **Verify temporary-courier admin permission boundaries on disposable PostgreSQL**, passed. The runtime test exercises delegated booking read, denial of incident read without `safety.read`, rejection of a NULL decision, and denial of a settlement-changing decision without `finance.manage`, while checking that denied operations leave incident, booking, and settlement states unchanged. The same run replayed the complete 230-migration main-plus-promotion chain and 47 disposable bootstraps successfully; all remaining steps in the job passed.

The owner login-first Playwright workflow also passed on the same head in run [52539147966](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52539147966). These are disposable CI/browser-preview results only. No production migration, permission grant, merge, or deployment was performed. Separate real production-role accounts and live device/push acceptance are still required.
