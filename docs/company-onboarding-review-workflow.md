# Company onboarding review workflow — 2026-12-30

## Scope
This is an internal Maaref-admin workflow only. Customers do not create tenants or provision their own applications. A Maaref platform owner records and manages the request from the commercial administration screen.

## Request lifecycle
- `draft`: internal setup details are being collected and may be edited.
- `submitted`: the platform owner has marked the record ready for review.
- `reviewing`: an authorized platform owner has started review.
- `rejected`: the request was rejected; it is terminal.
- `cancelled`: the request was cancelled; it is terminal.
- `approved`: reserved for a future atomic provisioning operation. The review-status RPC intentionally cannot set this value.

## Security
- All lifecycle changes go through `commercial_owner_update_company_onboarding_status`.
- The RPC requires `private.is_platform_admin()`, locks the request row, validates the transition, and writes a minimal audit event.
- The request-list RPC remains platform-owner-only and now returns all lifecycle states so records do not disappear when submitted.
- Direct table access remains revoked from `public`, `anon`, and `authenticated`.
- Review status changes do not create a tenant, membership, license, branding record, branch, operating unit, or public storefront.

## Next gated phase
A separate atomic provisioning RPC must convert a reviewed request into a tenant, owner membership, selected license and entitlement snapshot, branding, and any explicitly supported operating units. It must be idempotent, audit the full provisioning result without copying sensitive form data, and roll back all writes on any failure. Do not mark a request approved before that transaction succeeds.

## Validation boundary
The isolated workflow includes SQL checks for allowed transitions, non-owner denial, request visibility, and the no-tenant/no-license side-effect guarantee. At present, the repository-wide replay preflight blocks before PostgreSQL starts because the historical migration set has duplicate 14-digit versions, an unversioned directory bootstrap, incomplete CREATE TABLE source for several live courier relations, and a documented incomplete production migration history. Do not bypass the preflight or run migrations against production. The feature remains a draft until the full isolated replay and tests pass.
