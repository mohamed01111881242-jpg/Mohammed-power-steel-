# Commercial authorization model

Status: design and schema foundation only. This document does not claim that commercial tenant access is live.

## Identity boundaries

- Platform owner: the existing `private.is_platform_admin()` helper is the only current platform-owner identity check observed in production. It requires both the expected JWT email claim and a matching row in `public.platform_admins`.
- Reseller: `commercial.resellers.owner_user_id` identifies the reseller operator. Authorization additionally requires reseller status `active`, an effective contract window, and a valid product grant.
- Business tenant: `commercial.tenant_memberships` maps authenticated users to a commercial tenant with `owner`, `admin`, or `member` role and an explicit membership status. Only `active` memberships may authorize tenant operations.
- Existing `public.organizations` and `public.memberships` remain the operational marketplace model. They are not substituted for commercial tenants. A nullable `mapped_organization_id` is only an explicit integration mapping.

## Owner controls and reseller onboarding (feature branch)

Migration `20261217220000_commercial_reseller_operations.sql` adds:
- `commercial_owner_set_reseller_status`: owner-only activation, suspension and termination. A terminated reseller cannot be reactivated; an active status requires an in-window contract.
- `commercial_owner_set_reseller_collection_mode`: owner-only change between `central` and `reseller`. It updates the reseller's current mode only; existing license `collection_mode_snapshot` values remain unchanged.
- `commercial_reseller_create_tenant_with_license`: derives the reseller from `auth.uid()`, verifies active contract and effective product grant, checks plan lifecycle, price-setting permission and discount ceiling, and creates tenant + invited owner membership + license + copied entitlements in one transaction. The business owner accepts the invitation through `commercial_tenant_accept_owner_invitation`; only the invited user can activate their owner membership. The tenant becomes active only when its license is trialing/active and within its effective dates.

Quota semantics: `max_business_tenants` is product-specific and counts distinct tenants for that reseller with a license in `pending`, `trialing`, `active`, `grace`, or `suspended` status. `expired` and `cancelled` licenses do not consume the quota. A unique active-reseller-owner index prevents one account from ambiguously representing multiple active resellers. A transaction-scoped advisory lock serializes quota checks for the reseller/product pair. The reseller cannot choose a reseller ID or change their own grant.

Pricing semantics: if the owner has not enabled `may_set_customer_price`, the reseller must use the published plan price. If enabled, the reseller may set a price at or below the published plan price, within the granted maximum discount. Markup is not allowed in this RPC. The customer price and discount are snapshotted on the license.

Important limitation: this is still branch-only code. Products seeded as `planned` or `in_development` cannot be licensed; the product must be moved to `pilot` or `available` by an owner-controlled process and have an active plan. The reseller and owner portals cover onboarding and licensing. The finance migrations now add invoice, collection-report, payment-verification and remittance-settlement RPC foundations; the owner portal now has invoice issuance, commission-term controls, central-payment confirmation and review controls; the reseller portal now has collection and remittance reporting screens. A full tenant membership administration UI and invitation delivery/notification channel are also pending.

## Non-negotiable server-side rules

1. Every authorization decision is made in Postgres/RPC/RLS; hiding UI controls is not security.
2. Reseller access is scoped by `owner_user_id`, active reseller status, contract dates and effective product grants. Tenant reseller attribution must match the authenticated reseller.
3. Direct tenants have no reseller. Reseller-created tenants must have a reseller.
4. Tenant quota, discount and price-setting limits are checked transactionally on the server.
5. Only one active tenant owner is allowed by the membership partial unique index.
6. License entitlements are copied from the selected product plan; reseller cannot add entitlements beyond that plan.
7. Collection mode is snapshotted on each license. Changing the current reseller mode affects future licenses only.
8. Customer-reported collection is not proof of payment. Settlement confirmation is a separate owner-controlled, auditable action.
9. Audit history is append-only.
10. No commercial table is exposed directly until authorization tests cover both allowed and denied paths.

## Current limitations

- All commercial schema and RPC migrations remain on `feature/maaref-commercial-platform` only.
- No commercial migration has been applied to Supabase production.
- No runtime RPC or RLS identity tests have run. Structural SQL checks are authored but not executed.
- Reseller onboarding UI and scoped finance RPCs are present on the feature branch; no finance UI is integrated yet, and none of this is live in production.


## Commercial portal interfaces (feature branch)

- `commercial-admin.html` + `commercial-owner.js`: owner dashboard for reseller creation by registered account email, reseller activation/suspension/termination, collection-mode changes, and product grant limits.
- `reseller.html` + `commercial-reseller.js`: reseller-scoped dashboard for its own grants, product quota usage, tenants and licenses; creates a tenant and pending license through the server RPC only.
- `tenant-invite.html` + `tenant-invite.js`: the invited tenant owner signs in and accepts their invitation. The invitation is bound to the exact user selected by email at onboarding; unrelated accounts cannot accept it.
- Owner dashboard is linked from the existing `admin.html` owner header. The reseller portal is a standalone route to share with approved reseller operators.

The portals use the public Supabase client only for authentication and reviewed RPC calls. They do not query commercial tables directly. The reseller onboarding flow requires the customer's email to already belong to a Maaref account; invitation delivery is currently manual via a copyable link. No automatic email/SMS delivery is implemented.

The UI and RPC migrations are committed to the feature branch only. They are not deployed, and the commercial schema is not present in production. Do not use the pages against production until the full migration chain and runtime authorization tests pass on an isolated PostgreSQL environment.


## Catalog and reseller grant controls

Migration `20261217250000_commercial_owner_catalog_controls.sql` adds:
- Owner-only product lifecycle changes (`planned`, `in_development`, `pilot`, `available`, `retired`). Only `pilot` and `available` products may receive new licenses.
- Owner-only product plan creation with price, currency, billing period and active flag.
- Owner-only grant revocation through a timestamp. Revocation blocks new reseller license issuance but does not cancel or rewrite existing customer licenses.
- `revoked_at` is checked by the atomic reseller onboarding RPC and exposed in both dashboards.

The owner dashboard now exposes product lifecycle and plan management, reseller creation, activation/suspension/termination, collection mode, grant creation and grant revocation. The reseller dashboard displays quota usage, its own companies/licenses, and copyable owner-invitation links.

## Operational gaps still open

- Automatic email invitation delivery is not implemented; the reseller must send the generated invitation URL manually.
- Customer account creation, password recovery and full tenant-member management remain in the existing account experience, not this commercial portal.
- Finance foundation is now authored in `20261217260000_commercial_financial_ledger_and_settlements.sql` and `20261217270000_commercial_finance_history_and_dashboards.sql`: owner-issued invoices; collection-mode and commission snapshots; owner-configured reseller commission (default `none`); append-only financial ledger and terms history; reseller collection/remittance reports; owner verification/confirmation; owner and reseller scoped finance dashboard RPCs.
- Customer collection reports and reseller remittance reports are separate records. A reseller report remains unverified until owner review; a remittance remains pending until owner confirmation. Central/direct payments require a separate owner confirmation RPC.
- Finance RPCs do not expose commercial tables directly. They use authenticated execute grants and server-side identity checks; direct table grants remain revoked.
- No automated license renewal, grace-period transition job, or customer self-service upgrade/cancellation workflow is implemented.
- No runtime tests have been executed against PostgreSQL; the structural test files are authored only.


## Product grant revocation

- `commercial.reseller_product_grants` now carries `revoked_at`, `revoked_by`, and `revocation_reason`.
- The platform owner can revoke an active grant through `commercial_owner_revoke_reseller_product_grant`.
- Revocation blocks future onboarding/licensing through the reseller grant check. Existing tenant licenses and their entitlement snapshots are not silently rewritten.
- The owner dashboard exposes the revocation action and displays revoked grants as historical records.

## Portal implementation and validation status

- Commercial owner and reseller portal JavaScript files passed JavaScript parse checks in the development tooling.
- This is not a browser end-to-end test and does not prove Supabase RPC compatibility.
- The migration chain and SQL structural/runtime tests remain unexecuted against PostgreSQL. The feature branch must be deployed to an isolated test database before production consideration.


## Commercial finance and settlement foundation (feature branch only)

The finance layer is a database/RPC foundation, not a deployed accounting system:

- `commercial.invoices` snapshots tenant, license, reseller, collection mode, currency, invoice amount, commission terms, reseller commission and Maaref amount due.
- `commercial.reseller_financial_terms` is owner-controlled. The default is no commission. The owner must explicitly choose `none`, `percent`, or `fixed`; each invoice stores the terms used at issue time. Changes to current terms do not rewrite prior invoices.
- `commercial.financial_ledger` is append-only. Corrections must be represented by later reversal/adjustment events rather than editing ledger history.
- In central/direct collection, only the platform owner can confirm payments through `commercial_owner_confirm_central_payment`.
- In reseller collection, the reseller can report customer collection, but the report is not verified until the owner reviews it. The reseller separately reports remittance to Maaref; that remittance remains pending until owner confirmation.
- Owner and reseller finance dashboard RPCs return different scopes. The reseller dashboard filters invoices, reports, settlements and ledger rows by the reseller resolved from `auth.uid()`.
- Financial terms changes are copied to append-only `commercial.reseller_financial_terms_history`.
- Structural checks are in `supabase/tests/commercial-finance-structural-checks.sql`; they are authored but have not been run against PostgreSQL. The repository JavaScript validation workflow completed successfully on the feature branch; this validates JS syntax only, not database behavior.

Not yet implemented: bank/payment gateway integrations, downloadable invoice/receipt documents, accounting exports, invoice void/reversal workflow, periodic billing automation, and runtime concurrency/RLS tests. No fees, commission rates, or payment methods are assumed by this foundation.


## Owner master sidebar and company directory

The Maaref owner dashboard sidebar is reorganized into these workspaces:

1. Maaref management and executive overview.
2. Technology: control center, security/settings, AI operations and system reports.
3. Companies and intermediaries: reseller directory, reseller company directory, reseller grants and custom development portal.
4. Direct companies: direct-tenant directory, kept separate from reseller tenants.
5. Maaref commercial products: catalog lifecycle and active-license counts.
6. Platform operations: restaurants, orders, couriers, buses/city and ambassador operations.
7. Finance and collections: platform finance/subscriptions plus commercial invoicing and reseller settlements.
8. Support and notifications.
9. Growth and marketing: market listings, requests/offers and campaigns.

The dashboard uses `commercial_owner_admin_directory()`, an owner-only SECURITY DEFINER RPC, to separate direct tenants (`source_type='direct'` and no reseller) from reseller tenants (`source_type='reseller'` with a reseller attribution). It returns license/product status and reseller attribution for the owner dashboard. The new dashboard views are read-only directories; license changes, invoice actions, reseller grants and product lifecycle changes remain in the commercial administration portal. This is not a claim that all management actions are now embedded in the main dashboard.

The migration is `supabase/migrations/20261217280000_commercial_owner_admin_directory.sql`; structural checks are in `supabase/tests/commercial-owner-admin-directory-checks.sql`. Neither has been executed against PostgreSQL.


## Owner company management portal

- `commercial-companies.html` is the owner-facing company operations page linked from the direct-company and reseller-company sections in `admin.html`.
- Direct company creation resolves an already-registered Maaref account by normalized email; it creates a pending commercial tenant and an active owner membership. It does not issue a product license or invoice.
- `commercial_owner_set_tenant_status` is owner-only and locks the tenant row before changing status. Suspended tenants have pending/trialing/active/grace licenses suspended; closed tenants have those licenses plus suspended licenses cancelled. Re-activating a suspended tenant does not reactivate licenses automatically.
- Closing a tenant is terminal in this RPC. Reopening requires a separate controlled process rather than silently restoring prior access.
- The portal reads company and license information through `commercial_owner_admin_directory`; it does not query commercial tables directly.
- Owner license issuance is wired to `commercial_owner_issue_license`. The UI offers only products in `pilot` or `available` lifecycle with active plans; the RPC independently enforces product/plan eligibility and reseller grant rules.
- Browser and database runtime tests are still pending. The SQL migration and structural checks remain feature-branch artifacts and have not been applied to production.


## Commercial company support desk (feature branch)

Migration `20261218100000_commercial_company_support_desk.sql` adds a separate support workflow for direct companies, resellers, and reseller-created companies. It does not reuse the operational marketplace support-case tables.

- `commercial.support_staff` stores support level (1–3), active state, scope (all / one tenant / one reseller), and an explicit capability list.
- `commercial.support_cases` stores the target company/reseller, priority, SLA deadline, department, status, and assigned agent.
- `commercial.support_case_messages` separates public replies from internal notes.
- `commercial.support_case_audit` is append-only and records case, assignment, status, and assisted-access consent actions.
- `commercial.support_assist_sessions` records a scoped assistance request. A company owner/admin must approve it; an approved record expires after 30 minutes. This is a consent/audit record only: it does not impersonate the company user or bypass tenant RLS. A true temporary delegated workspace session remains a separate implementation and security-review task.

Server-side rules:
- Only an active tenant owner/admin or reseller owner can open a commercial support case.
- Staff access is limited by active staff status, capability, assigned case, support level, and tenant/reseller scope.
- Level 1 handles assigned customer-service cases; level 2 can assign/transfer, add internal notes, escalate internally, and request assistance; level 3 can oversee all cases within their scope and manage team permissions when granted.
- Only the platform owner can add, disable, or reconfigure commercial support staff.
- Finance, commercial licensing, and technical code changes remain separate escalation destinations; support staff do not receive those permissions by default.
- Notification events are queued for new assignments, critical cases, replies, and assistance-consent decisions.

Interfaces added on the feature branch:
- `commercial-support.html` / `commercial-support.js`: owner and support-staff console.
- `commercial-company-support.html` / `commercial-company-support.js`: company/reseller ticket intake, reply history, and assistance-consent decisions.
- Entry points are linked from the owner support navigation, company portal, and reseller portal.

Status: migration and structural checks are authored on the feature branch only. They have not been run against an isolated PostgreSQL database, production, or a browser session. The support UI is not live until the complete migration chain passes isolated authorization tests and a safe preview deployment is configured. Do not apply the migration to production or merge this branch as part of this step.
