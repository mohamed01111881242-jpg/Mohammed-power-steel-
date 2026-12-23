# Digital Menu Add-on Request Lifecycle — Development Implementation Record
Date: 2026-12-23
Branch: `feature/maaref-commercial-platform`
Migration: `supabase/migrations/20261223150000_commercial_addon_request_lifecycle.sql`
Scope: development branch only; no production DDL/DML.

## Implemented in the development branch

The migration adds `commercial.addon_requests` with:
- tenant, product, optional requested plan and requester identity;
- per-tenant/requester idempotency key plus canonical payload fingerprint;
- request configuration and notes;
- review decision, reviewer, timestamps and reason;
- approved plan and linked license after activation;
- constrained lifecycle states and a single-open-request-per-tenant/product index.

The table has RLS enabled and direct API table privileges revoked. Access is through SECURITY DEFINER RPCs with explicit execute grants.

### RPC surface

| RPC | Authorization and behavior |
|---|---|
| `commercial_tenant_list_addon_catalog(p_tenant_id)` | Active tenant membership; returns menu modules and active plan terms. |
| `commercial_tenant_submit_addon_request(...)` | Active tenant owner/admin only; explicit tenant scope; validates module lifecycle and plan; rejects an existing effective license; idempotent under concurrent retry. |
| `commercial_tenant_list_addon_requests(p_tenant_id)` | Active tenant membership; returns only that tenant's request history. |
| `commercial_owner_list_addon_requests(...)` | Platform owner only; bounded pagination and optional status filter. |
| `commercial_owner_review_addon_request(...)` | Platform owner only; row lock; approve/reject/needs-information; approval requires product lifecycle pilot/available and an active matching plan. |
| `commercial_owner_activate_addon_request(...)` | Platform owner only; row lock and tenant lock; uses the canonical hardened license-issuance RPC; returns an existing license on repeated activation; trial/complimentary grants require a future finite end date. |

Paid/trial/complimentary are owner decisions. Complimentary requires zero purchased price and a finite end date. Trial must create a trialing license with a finite end date. Approval is not activation: entitlement is unlocked only by a valid license.

## Test coverage added

- `supabase/tests/commercial-addon-request-lifecycle-contract.sql`: RLS, no direct table access, SECURITY DEFINER, execute ACLs, tenant scoping, row locks, idempotency and uniqueness guards.
- `supabase/tests/commercial-addon-request-lifecycle-runtime.test.mjs`: disposable-local-Supabase tests for tenant catalog isolation, owner/admin submission, idempotent retry, payload mismatch, ordinary-member denial, cross-tenant denial, owner-only review, lifecycle gate before pilot, activation, repeated activation, duplicate-license prevention and audit events.
- `.github/workflows/test-commercial-branch-license-hardening.yml`: applies the commercial migrations on a disposable local Supabase stack and runs structural plus runtime matrices.

Latest isolated run `51338114434` completed successfully on migration commit `9f450db72a6a0a5d290610d8d7e6da229cac3d13`. The migration chain loaded, the structural security checks passed, the branch authorization matrix passed, the existing commercial license issuance runtime matrix passed, and the add-on lifecycle runtime matrix passed. The disposable local Supabase stack was stopped successfully. Earlier run `51337622026` exposed the malformed/duplicated SQL file; it was rebuilt as one transaction (one BEGIN, one COMMIT, six RPC definitions) and then passed the complete isolated workflow. No production changes were made.

## Not yet delivered / release blockers

1. The new migration is not applied to production. It must pass the isolated workflow first, then be reviewed and separately approved before any deployment.
2. No optional module products or plans were seeded. The catalog returns only owner-created menu modules with eligible lifecycle and active plans; no prices or quotas are invented.
3. The restaurant-facing add-on UI and owner review UI are not yet connected to these RPCs. No fake/localStorage controls were added.
4. Each add-on still needs its own server-side capability enforcement in the feature operation before it can be sold or enabled.
5. The checkout remains on the existing three-write flow. It still lacks atomic server-side catalog price validation and server idempotency; the older historical atomic RPC is not safe to transplant.
6. Full historical migration replay remains a separate blocker; this focused commercial workflow does not certify the entire platform schema history.

## Safety boundary

- No production data rows were queried for this implementation.
- No production schema or settings were changed.
- No plan, price, tenant, license, or product lifecycle was created/changed in production.
- No merge to `main`.
