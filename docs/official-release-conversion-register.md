# Maaref Commercial — Official Release Conversion Register

**Review date:** 2026-12-20  
**Branch:** `feature/maaref-commercial-platform`  
**Purpose:** convert independently completed products to official operation without holding all products behind the Mersal and Sports pilots.

## Release policy

A product may be marked **Official** only after its own server-backed workflow, tenant/branch authorization, data persistence, audit trail, operational failure handling, and release checks pass. A published HTML preview or green deployment workflow is not sufficient.

Statuses used here:
- **Preview** — browser/demo UI; not approved for real customer or company data.
- **Backend foundation / unverified** — relevant migrations or RPCs exist in source, but deployed parity and authenticated runtime behavior are not proven.
- **Pilot candidate** — may enter isolated staging acceptance after its dependencies pass; not production.
- **Official** — all release gates passed with evidence. No product is promoted to this status by this document.

## Current evidence-based classification

| Product / area | Evidence in branch | Current status | Required next gate |
|---|---|---|---|
| Platform owner / company & reseller administration | Commercial migrations for catalog, memberships, owner controls, reseller operations, licensing, team permissions, and support; preview pages also exist | Backend foundation / unverified | Reconcile deployed migration ledger; authenticated owner/reseller role tests; two-tenant isolation; support scope tests |
| Company support desk | Support migrations and preview UI | Backend foundation / unverified | Test real scoped staff accounts, case lifecycle, notifications, owner escalation, and audit |
| Shared booking engine | `commercial-booking-engine-preview.html`; product coverage review states booking conflict prevention is browser-local only and server atomic booking is not implemented | Preview | Implement/review server booking model and atomic overlap protection; test tenant/branch/resource scopes |
| Sports facilities pilot | Sports dashboards and detailed pilot runbook/specs; backend readiness review says NO-GO and requires sports-specific branch/resource provisioning and server booking checks | Pilot candidate (not provisioned) | Complete isolated backend schema/RPC/security tests; test concurrent same-slot claims, closures, permissions, and tenant/branch isolation |
| Mersal / on-demand delivery | `commercial-on-demand-delivery-preview.html`; coverage review documents browser-local demo flows and lists missing live dispatch, tracking, notifications, finance, and tenant isolation | Preview | Restore/reconcile courier schema; complete authenticated order/offer/accept/pickup/delivery tests; prove dispatch atomicity and tenant isolation; device notification tests |
| Restaurant menu / storefront | Restaurant branch/storefront migrations exist in source; storefront must remain unpublished until security review | Backend foundation / unverified | Verify deployed migration parity, public-field disclosure, tenant entitlements, branch access, menu/order persistence |
| Salon, medical admin, pharmacy, property/hotel/venue/rental, transport/education/contractors | Catalog/specification and preview pages are present; no product-specific end-to-end production evidence established in this review | Preview / specification | Select one product at a time for backend and acceptance review; medical remains administrative only; pharmacy requires pharmacist/customer approval controls |

## First release track: independent products

1. **Company/reseller foundation and support:** verify deployed schema parity and real authenticated role boundaries first. Do not create or activate production tenants during this stage.
2. **Restaurant menu/storefront:** independently verify branch and public storefront behavior. Keep public publication disabled until the disclosure tests pass.
3. **Shared booking engine:** implement and verify server-side transactional booking before enabling any business template.
4. **Sports pilot:** continue in parallel with Mersal after booking foundation is safe; use synthetic users and no public booking.
5. **Mersal:** continue in parallel with sports; keep live dispatch, payments, and customer traffic disabled until acceptance.

## Non-negotiable promotion gates

- Migration parity is documented for the exact release commit; no guessed bootstrap SQL.
- Tenant A and Tenant B are tested with separate authenticated identities; cross-tenant reads and writes are denied.
- Branch/resource scoping, membership revocation, entitlement enforcement, and role escalation denial pass.
- Business workflow writes are persisted by the backend; browser localStorage simulations do not count.
- Concurrency checks pass for booking overlap and delivery assignment.
- Audit records and safe operational failure paths are verified.
- Android APK is installed and tested on a physical device where the product depends on mobile delivery; background push and tenant targeting are verified.
- Public pages and real customer traffic remain disabled until the relevant security review passes.

## Change boundary

This register is documentation only. It does not apply migrations, alter Supabase data, RLS, grants, RPCs, Firebase settings, production tenants, secrets, public publication settings, or the `main` branch. Production changes and persistent tenant creation require a separate explicit approval for the exact operation.
