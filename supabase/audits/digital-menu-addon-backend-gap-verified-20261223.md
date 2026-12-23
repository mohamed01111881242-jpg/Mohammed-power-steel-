# Digital Menu Add-on Backend Gap — Read-only Verification

Date: 2026-12-23
Branch: `feature/maaref-commercial-platform`
Scope: metadata only; no customer, tenant, order, or other business rows queried.

## Verified production facts

Read-only PostgreSQL catalog inspection of project `llkxjglbxxsrhagjfhqx` confirmed:

- The commercial platform has a base product/plan/license model.
- Existing owner RPCs include product creation/update, product lifecycle, plan creation/update, plan entitlement writes, license issuance/update, and owner dashboards.
- Tenant-facing RPCs include company dashboard, team dashboard, branch dashboard/create, branding update, and publication control.
- The production catalog contains no commercial/public relation whose name matches `%addon%`, `%feature_request%`, or `%entitlement_request%`.
- The production public RPC catalog contains no function named for addon requests, addon review/approval, addon checkout, or tenant addon entitlement activation.
- The existing plan entitlement writer is generic; it is not itself a request/review/approval workflow, does not create a customer request, and does not implement payment/waiver/trial decision history.
- Existing `digital-menu-manager.html` displays current license information but explicitly does not mutate licenses or permissions. It has no addon request/review controls and does not simulate them in browser storage.

## Product readiness distinction

The platform's base commercial licensing foundation exists, but the optional-addons lifecycle is not implemented in production. These are separate claims and must not be conflated.

The product lifecycle and plan/license RPCs do not authorize making `digital_menu` available. Existing catalog state and release gates remain authoritative; no lifecycle transition, plan creation, tenant creation, or license issuance was performed during this review.

## Required implementation contract before UI

Implement a server-side lifecycle with auditable records and owner-only decisions:

1. Read the available addon catalog and its current eligibility/pricing rules.
2. Tenant owner submits an addon request with tenant, product/addon key, requested scope, and an idempotency key.
3. Server validates tenant membership, active tenant, product eligibility, and existing entitlement to prevent duplicates.
4. Platform owner reviews: approve, reject, trial, waive, or request changes; store actor, reason, timestamps, and decision metadata.
5. Approved decisions create/extend an entitlement only through a server-side transaction and only after any required commercial conditions are satisfied.
6. Tenant dashboard shows request state and effective entitlement from the server, never from localStorage.
7. Expiry/revocation stops capability checks without deleting tenant data.
8. RLS and RPC tests cover tenant isolation, non-owner denial, repeated submissions, concurrent decisions, trial expiry, waiver, rejection, and audit completeness.

## Safe next step

Build the request/review schema and RPCs as a reviewed development migration only after replayable isolated schema is available and the exact source dependencies are restored. Then test the workflow against disposable PostgreSQL. Do not apply DDL/DML to production or add UI controls that call nonexistent RPCs.

## Release status

- Metadata inspection: complete.
- Add-on request/review backend: missing.
- Add-on UI: intentionally not presented as functional.
- Production changes: none.
- Main merge: none.
