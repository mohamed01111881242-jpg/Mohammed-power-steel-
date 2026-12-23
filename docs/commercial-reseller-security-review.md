# Reseller authorization, isolation and finance security review

**Status:** review specification only. No SQL from this review has been applied to Supabase.  
**Target branch:** `feature/maaref-commercial-platform`  
**Production project:** currently has no commercial RLS policies in `pg_policies`; the feature-branch commercial migrations are not deployed there.

## 1. Findings: reuse the existing model

The feature branch already contains the core reseller model. Do not create a parallel `reseller_accounts` table or a second tenant-link table:

- `commercial.resellers` is the reseller account/contract record; `owner_user_id` identifies its operator.
- `commercial.business_tenants.reseller_id` is the authoritative tenant-to-reseller relationship. Direct tenants must have no reseller attribution.
- `commercial.reseller_product_grants` controls product eligibility, quota, price-setting and discount bounds.
- `commercial.tenant_memberships` controls the invited tenant owner and company membership.
- `commercial.invoices.reseller_id` and `collection_mode_snapshot` preserve invoice attribution and collection terms.
- `commercial.collection_reports` and `commercial.settlement_records` are separate: customer collection reporting is not the same as the reseller remitting Maaref's due amount.
- `commercial.financial_ledger`, `commercial.reseller_financial_terms_history` and `commercial.audit_log` provide the existing event/history foundation.

The tenant creation RPC already uses a transaction-scoped advisory lock for the reseller/product quota check. Keep this atomic server-side check; do not reproduce quota enforcement in browser code.

## 2. Access model decision

**Keep commercial base tables RPC-only.** The reviewed migrations enable RLS and revoke direct table privileges. The production inspection returned zero policies in the `commercial` schema. This is a deliberate deny-by-default boundary, not a missing read policy to be fixed by granting broad access.

- Do not add permissive reseller table policies merely to make the portal work.
- Do not grant `SELECT/INSERT/UPDATE/DELETE` on commercial tables to `anon` or `authenticated`.
- Reseller and owner portals should call reviewed RPCs only.
- A reseller RPC must resolve reseller identity from `auth.uid()`; it must never trust a client-supplied reseller ID for self-service.
- Owner RPCs may accept a target reseller ID only after checking `private.is_platform_admin()` (or a separately reviewed owner permission).
- All exposed SECURITY DEFINER RPCs must use `SET search_path = ''`, fully qualified object names, explicit auth checks, and explicit EXECUTE grants to `authenticated`; revoke from `PUBLIC` and `anon`.
- Internal/unfiltered dashboard RPCs must have no PUBLIC, anon, or authenticated EXECUTE grants.
- Never expose the service-role key in any browser or APK.

This is safer than direct RLS policies for the present architecture. If direct table reads are ever required, design a separate policy migration with explicit row predicates and UPDATE `USING` plus `WITH CHECK`; do not weaken this RPC-only boundary as a shortcut.

## 3. Identity and lifecycle requirements

For reseller self-service writes, resolve the account by `commercial.resellers.owner_user_id = auth.uid()`, then require:

1. `status = 'active'`.
2. Current time is within the contract window (`contract_starts_at` inclusive, `contract_ends_at` exclusive; null end means no scheduled end).
3. The requested tenant/product is covered by a non-revoked, in-date product grant.
4. The product and plan lifecycle allows new licenses.
5. Tenant, license and copied entitlements all use the same server-resolved reseller ID.
6. The authenticated user cannot choose or rewrite `reseller_id`, quota, product grants, collection mode, commission terms, or audit actor.
7. Tenant quota is counted and reserved atomically under the existing advisory lock.

Suspended/terminated/expired reseller accounts must not create tenants, submit new customer collection reports, or report remittances. Historical financial visibility after suspension is a separate read-only retention decision; it must not permit writes.

## 4. Tenant isolation and ownership

- One commercial tenant belongs to at most one reseller through `business_tenants.reseller_id`.
- A reseller can see only tenants whose `reseller_id` equals the reseller resolved from its authenticated account.
- Invoices, collection reports, settlements, ledger rows and support cases must inherit and validate the same reseller attribution through their parent tenant/invoice.
- Reject mismatches between tenant, license, invoice, report, settlement and reseller IDs, including when a client supplies a valid ID from another tenant.
- Direct tenants remain separate (`source_type='direct'`, `reseller_id IS NULL`). Internal Maaref operational tenants remain outside commercial reseller accounting and quota calculations.
- Do not let a tenant administrator reassign the tenant to another reseller or promote themselves to platform owner/reseller owner.

## 5. Finance and audit requirements

- Invoice issue snapshots collection mode and commission terms. Later changes to reseller terms must not rewrite old invoices.
- Customer collection report: reseller-submitted, pending review, and not proof of payment until owner verification.
- Remittance report: separate record and owner confirmation; cap at the outstanding Maaref due amount.
- Enforce cumulative amounts under a row lock on the invoice/settlement parent so concurrent submissions cannot over-collect.
- Add a caller-supplied idempotency key with a unique constraint before enabling retryable collection/remittance submissions. If an existing migration does not provide this, treat it as a gap; do not rely only on a browser-side duplicate guard.
- Audit actor IDs and timestamps must be server-derived. Audit/ledger/history rows are append-only; corrections are reversal/adjustment events.
- No reseller commission percentage, fixed amount, or payout basis is assumed by this review.

### Business decision still open: commission earning basis

The existing invoice RPC calculates and snapshots reseller commission from the **invoice amount at issue time**. That is a billed-amount basis, not necessarily a cash-collected basis. Before commercial activation, the contract must state whether commission is earned on:
- invoice issued,
- customer cash actually collected and verified, or
- a separately agreed milestone.

Do not silently change this calculation. The choice affects partial payments, refunds, rejected collection reports and reseller statements.

## 6. Required security test matrix

| Test | Expected result |
|---|---|
| Reseller A reads reseller B tenant/invoice/report/settlement | Deny / empty |
| Reseller A submits a report for reseller B invoice | Deny |
| Reseller accesses direct tenant | Deny |
| Client forges reseller_id or tenant attribution | Deny |
| Suspended/terminated/expired reseller writes | Deny |
| Product grant revoked or out of date | New license denied |
| Two concurrent tenant creates at quota boundary | At most quota count succeeds |
| Tenant/license/entitlement insert partially fails | Entire transaction rolls back |
| Non-owner calls owner contract/grant/finance RPC | Deny |
| Anonymous calls any reseller RPC | Deny |
| PUBLIC has EXECUTE on a SECURITY DEFINER RPC | Test failure |
| Direct anon/authenticated table privileges or RLS policies appear | Test failure until separately reviewed |
| Duplicate collection/remittance idempotency key | One event only |
| Collection reports exceed invoice outstanding balance | Deny |
| Remittance exceeds Maaref due amount | Deny |
| Collection report not yet verified | Invoice remains unpaid |
| Reseller terms change after invoice issue | Old invoice snapshot unchanged |
| Ledger/audit/history UPDATE or DELETE | Deny |
| Internal Maaref tenant included in reseller quota/revenue | Test failure |

## 7. Files and checks

- Structural SQL assertions: `supabase/proposed/20261220_reseller_access_security_checks.sql`.
- This review and test matrix: `docs/commercial-reseller-security-review.md`.
- Run the structural assertions only after applying the complete feature migration chain to an isolated PostgreSQL database.
- Then run two-reseller runtime tests with separate authenticated sessions and concurrent quota/report submissions.
- Production migration, RLS changes, grants, RPC changes and tenant creation are explicitly out of scope for this proposal.

## 8. Current evidence and limits

A read-only inspection of the connected Supabase project found reseller RPCs configured as SECURITY DEFINER with an empty search path; the sampled reseller RPCs had no anon/PUBLIC EXECUTE and authenticated EXECUTE was present. The same inspection found no commercial RLS policies. This describes the currently connected database, not a successful test of the feature-branch migrations.

The feature branch contains the broader reseller lifecycle and finance implementation, but its structural SQL checks and runtime isolation tests have not been executed against an isolated PostgreSQL database. A successful file commit or JavaScript parse check is not proof of database security.
