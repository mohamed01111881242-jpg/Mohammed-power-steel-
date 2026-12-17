# Maaref Commercial Platform — Architecture & Isolation Plan

Status: approved design baseline; implementation has not started.
Development branch: feature/maaref-commercial-platform
Production branch: main (must remain unchanged by this work).

## Non-negotiable protection rule

The commercial/reseller product is a parallel capability. It must not change the current Maaref customer, courier, restaurant, supervisor, support, bus, notifications, or deferred marketplace flows. No production migration, deployment, or merge to main is allowed as part of the initial design phase.

## Product model

Maaref remains the platform owner and shared software product. It can provision:

1. Direct customers: one business tenant licensed directly by the platform owner.
2. Resellers: partner accounts with a controlled right to provision downstream business tenants.
3. Reseller customers: tenants created by a reseller, subject to that reseller's product, count, feature, and term limits.

The platform owner has global oversight. A reseller can only see and manage its own downstream tenants. A business tenant can only access its own users, branches, operational data, branding, and enabled modules.

## Collection modes

The platform owner selects one mode per reseller (and may define a direct-customer billing profile separately):

- central: downstream business pays the platform. The ledger records gross collection, platform share, reseller commission, settlement status, and payout due.
- reseller: reseller collects from its downstream business. The ledger records the downstream invoice, reseller-reported collection evidence, reseller license/platform fee, amount due to the platform, and reconciliation status.

Changing a reseller's collection mode must apply prospectively only. Historical invoices and ledger entries retain their original mode and rate snapshots. A record is not considered paid merely because a reseller marks it as collected; payment confirmation/reconciliation is a separate state.

## Suggested isolated data domain

Do not repurpose the existing public.organizations records as commercial tenants without a reviewed migration and explicit mapping. Do not repurpose the existing qafla.tenants domain: it belongs to the separate Qafla sales/CRM product and currently has no tenant rows.

Create a dedicated schema/domain (proposed name: commercial) with entities along these lines:

- resellers: owner, status, permitted products, tenant quota, collection mode, contract dates.
- business_tenants: customer business identity, source (direct/reseller), reseller reference (nullable), status, owner contact, optional Maaref organization mapping.
- products: sellable systems/modules and versions.
- tenant_licenses: plan, product, start/end, status, limits, feature entitlements, immutable pricing snapshot.
- tenant_branding: display name, logo, colors, custom domain and verification status.
- tenant_modules: enabled modules per tenant.
- billing_accounts, invoices, collection_events, reseller_commissions, settlements: auditable financial records.
- commercial_audit_log: actor, action, entity, timestamp, before/after metadata.

Exact schema and constraints must be finalized only after reviewing current auth helpers, role tables, grants, RLS policies, and app routing.

## Security requirements

- Enforce access in Postgres RLS and server-side authorization, never only by hiding UI.
- Derive tenant and reseller scope from authenticated membership/claims or trusted server-side lookups; never trust a client-supplied tenant/reseller ID by itself.
- Platform-owner powers must use a narrow, audited authorization path.
- Reseller authorization must include ownership of the downstream tenant and active reseller license.
- Prevent cross-tenant reads/writes, privilege escalation, reseller reassignment, and self-granting of modules or quotas.
- Use immutable snapshots for contract, price, commission, collection mode, and entitlement values used by historical records.
- Keep secrets and payment credentials out of browser storage and public tables.

## UI boundaries

New surfaces should be separate from current operational pages:

- Platform owner portal: proposed platform-owner.html.
- Reseller portal: proposed reseller-portal.html.
- Tenant onboarding/branding setup: separate commercial onboarding flow.

Existing admin.html remains the Maaref operational admin console. Do not overload it with reseller billing or commercial provisioning until a separately reviewed integration plan exists.

## Delivery sequence

1. Read-only audit of current repository, database schemas, RLS, auth helpers, and existing organization/subscription relationships.
2. Finalize data model and threat model; write migrations only on this feature branch.
3. Build owner/reseller UI shells against isolated test data.
4. Add database policies and automated cross-tenant authorization tests.
5. Add provisioning, branding, module entitlements, and collection ledgers.
6. Run regression tests for existing Maaref flows.
7. Review migration diff and release plan; only then consider a controlled merge/deployment with explicit approval.

## Initial audit findings (2026-12-17)

- GitHub repository default branch is main; a separate feature branch was created for this work.
- Supabase project is active and contains an existing public.organizations model used throughout Maaref.
- A separate qafla schema exists with tenant-scoped tables and RLS policies. Its domain is distinct and must not be silently reused for Maaref commercial reselling.
- qafla.tenants currently returns no rows.
- Current Maaref organization rows exist; these are live operational data and must not be reclassified as commercial tenants as part of this project.
- The presence of RLS on the Qafla tables is not proof that the proposed commercial domain is implemented or safe. Each new table and policy requires dedicated review and tests.
