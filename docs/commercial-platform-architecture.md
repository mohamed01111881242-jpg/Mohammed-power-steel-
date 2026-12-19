# Maaref Commercial Platform — Architecture & Isolation Plan

Status: approved design baseline; first custom-development portal slice committed on the feature branch; database migration is not applied and production remains unchanged.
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

## Sellable product catalog

The commercial catalog must support independently licensed products as well as bundles. Initial product identifiers:

- `restaurant_delivery`: restaurant operations plus delivery management.
- `digital_menu`: standalone electronic restaurant menu product, independently sellable without purchasing restaurant operations or delivery.
- `restaurant_suite`: optional bundle combining `digital_menu` with restaurant order/operations management.
- `restaurant_delivery_suite`: optional bundle combining menu, restaurant operations, and delivery management.
- `booking_management`: independently licensed shared booking and appointment engine with activity templates (sports, salon, clinic scheduling, real-estate viewings, hotels, venues, and rentals).
- `on_demand_delivery`: independently licensed on-demand delivery marketplace with customer, courier, merchant, dispatch, and support experiences; supports store delivery, buy-anything, point-to-point delivery, and courier offers where licensed.

The `on_demand_delivery` product is not the same as the `restaurant_delivery` bundle or Maaref's internal courier operations. The `booking_management` product is also separate. Each has its own tenant-scoped operational data, entitlement gates, authorization tests, and release approval.

Products and bundles must be represented as catalog entries with explicit module entitlements. A bundle is a commercial offer, not a reason to duplicate the underlying module implementation. License provisioning expands a purchased bundle into its included entitlements while preserving the purchased product and price snapshot for billing/audit.

### Digital menu — standalone product requirements

A restaurant must be able to buy and operate the electronic menu by itself, even if it does not use Maaref's restaurant or courier operations. It must be available both to direct customers and through authorized resellers.

Minimum customer-facing capabilities:

- A public menu URL for the restaurant, with a configurable restaurant slug/name where available.
- QR code generation for printing and placing on tables; QR codes resolve to the correct published menu or branch menu.
- Menu categories and items with names, descriptions, photos, and prices.
- Item options and paid/free add-ons (for example size, extras, and preparation choices).
- Offers/discounts and the ability to mark items unavailable without deleting them.
- Restaurant branding: logo, theme colors, and basic presentation settings.
- Multi-branch support with branch-specific menus, availability, and prices where licensed.
- A restaurant-owner dashboard to create, edit, preview, publish, pause, and manage the menu.
- Optional order handoff by WhatsApp or electronic order intake, controlled by the purchased plan. WhatsApp handoff must not be represented as automated messaging unless an authorized integration is configured.
- Responsive customer menu experience on mobile and desktop, with accessible text and clear prices.

### Digital menu plans and entitlements

The catalog should allow configurable plans rather than hard-coded pricing. Suggested entitlement dimensions:

- Number of branches.
- Number of menu items and categories (or an unlimited flag).
- Number of staff accounts.
- Number of themes/branding options.
- QR code generation and downloadable print assets.
- Item options/add-ons and promotions.
- Branch-specific menu/pricing.
- WhatsApp order handoff.
- Native electronic order intake and order-management integration.
- Custom domain and advanced analytics, if later offered.

The owner controls plan prices, trial/grace periods, feature entitlements, reseller availability, and license terms. Resellers may sell only the products and plans explicitly granted to them, within their quota and pricing/discount authority. A reseller must not be able to create or grant unlicensed features.

Commercial packaging examples (not fixed prices):

1. Digital Menu — one restaurant/one branch.
2. Digital Menu Multi-Branch — menu with licensed branch limits.
3. Digital Menu + Order Intake — menu plus electronic order capture.
4. Restaurant Operations — restaurant management without requiring a standalone menu purchase if the plan includes it.
5. Restaurant + Delivery — restaurant operations and delivery capabilities.
6. Complete Restaurant Suite — digital menu, restaurant operations, and delivery together.

The owner may change package composition for future sales. Existing licenses retain their purchased entitlement and price snapshots unless an authorized renewal/change is recorded. Do not silently remove paid features from active licenses.

### Menu tenancy and publishing safeguards

- Every menu, category, item, branch, QR target, and order-intake record must be scoped to its licensed business tenant.
- Public menu reads may expose only explicitly published menu content; drafts, private settings, customer/staff data, and internal operational records remain protected.
- Public menu identifiers/slugs must be unique within the chosen routing strategy and must not disclose internal tenant IDs.
- A tenant may publish only while its relevant license is active or within an owner-defined grace period.
- Suspending a license must follow a defined policy (for example, hide public menu after grace period) and must not delete menu content or historical orders.
- QR codes must remain stable across ordinary menu edits; changing a slug/domain requires controlled redirect or QR regeneration behavior.
- Branch access, staff roles, and menu edit permissions must be enforced server-side.
- If electronic order intake is enabled, orders must be isolated by tenant and branch and must not enter the existing Maaref delivery workflow unless the tenant has the matching licensed integration.
- Keep public menu pages lightweight and independent of the internal operational dashboard.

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
- product_bundles: bundle composition and effective dates.
- product_plans: configurable plan definitions and commercial terms.
- product_entitlements: feature/limit definitions for each plan or license.
- tenant_licenses: plan, product, start/end, status, limits, feature entitlements, immutable pricing snapshot.
- tenant_branding: display name, logo, colors, custom domain and verification status.
- tenant_modules: enabled modules per tenant.
- menu_branches, menus, menu_categories, menu_items, menu_item_options: tenant-scoped digital-menu content (exact normalization to be finalized after schema review).
- menu_publications: published version/state and public routing identifier.
- menu_qr_codes: branch/menu target and generated asset metadata.
- menu_order_channels: enabled WhatsApp handoff or electronic order-intake configuration.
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
- Digital menu public experience and restaurant menu-management dashboard: separate surfaces, with public pages exposing published menu data only.

Existing admin.html remains the Maaref operational admin console. Do not overload it with reseller billing or commercial provisioning until a separately reviewed integration plan exists.

## Delivery sequence

1. Read-only audit of current repository, database schemas, RLS, auth helpers, and existing organization/subscription relationships.
2. Finalize data model and threat model; write migrations only on this feature branch.
3. Build owner/reseller UI shells against isolated test data.
4. Add database policies and automated cross-tenant authorization tests.
5. Add provisioning, branding, module entitlements, and collection ledgers.
6. Implement the digital menu as a separately licensed product, then add optional integrations to restaurant operations/order intake.
7. Run regression tests for existing Maaref flows.
8. Review migration diff and release plan; only then consider a controlled merge/deployment with explicit approval.

## Initial audit findings (2026-12-17)

- GitHub repository default branch is main; a separate feature branch was created for this work.
- Supabase project is active and contains an existing public.organizations model used throughout Maaref.
- A separate qafla schema exists with tenant-scoped tables and RLS policies. Its domain is distinct and must not be silently reused for Maaref commercial reselling.
- qafla.tenants currently returns no rows.
- Current Maaref organization rows exist; these are live operational data and must not be reclassified as commercial tenants as part of this project.
- The presence of RLS on the Qafla tables is not proof that the proposed commercial domain is implemented or safe. Each new table and policy requires dedicated review and tests.
- The digital menu is specified here as a standalone sellable product and as an optional component of restaurant bundles; it has not yet been implemented in the application or database.

## Expanded read-only database/security audit (2026-12-17)

This section records observations from a read-only inspection of the active Supabase project. No schema, data, policy, grant, or production setting was changed.

### Existing Maaref tenancy and subscriptions

- `public.organizations` is an operational provider/business directory with fields including `account_type`, `created_by`, public-listing flags, service areas, and contact data. It is not a ready-made commercial tenant registry.
- `public.memberships` links users to organizations through `organization_id`, `user_id`, and `member_role`; the default member role is `owner`.
- Existing organization RLS policies allow creator insert, member/platform-admin read, public-directory read for listed organizations, and owner/admin update. Membership policies allow self-read or organization owner/admin team read, owner/admin updates, and creator-scoped owner insertion.
- Existing subscription tables already exist: `subscription_plans`, `subscriptions`, and `subscription_payments`. Their current model is organization-linked. Plan reads are public for active plans; plan management is platform-admin-only; subscription/payment reads are limited to platform admins or organization owner/admin. This model should be mapped and assessed, not overwritten or assumed to cover reseller licensing and financial settlements.
- Existing operational tables inspected in `public`, `qafla`, and `private` showed RLS enabled on the listed application tables. RLS being enabled is not proof that every policy is complete or correctly scoped.

### Existing authorization helpers

- `private.is_org_member(uuid)`, `private.has_org_role(uuid,text[])`, `private.is_platform_admin()`, and `private.has_platform_permission(text)` are SECURITY DEFINER helpers with an empty search_path and explicit authenticated execution grants in the inspected ACLs.
- Platform-admin detection checks both the authenticated JWT email against the configured owner email and membership in `public.platform_admins`. Staff permission checks consult active rows in `public.platform_admin_staff`.
- The commercial domain should reuse neither role assumptions nor client-supplied tenant IDs without a reviewed authorization design. New commercial helpers must use fixed search paths, narrow grants, explicit ownership checks, and dedicated tests.

### Security lint items requiring separate remediation review

- Supabase security checks reported 3 SECURITY DEFINER notification/admin RPCs executable by `anon`, plus a large set executable by `authenticated`. The three anon-callable RPCs inspected each contain an internal `private.has_platform_permission('reports.read')` guard, but their broad EXECUTE grants should still be narrowed after verifying callers and regression tests.
- The linter also reports leaked-password protection disabled and the `pg_net` extension installed in `public`.
- These are existing-project findings, not changes introduced by the commercial-platform branch. Do not mass-revoke grants or alter existing notification/admin functions as part of this commercial feature. Remediation needs a separate, function-by-function review and explicit release plan.

### Audit conclusion

The current database has reusable organization membership and subscription concepts, but reseller hierarchy, product-level entitlements, standalone digital-menu licensing, immutable reseller collection snapshots, and commercial settlement ledgers are not established by the inspected schema. Continue with a non-destructive design and a dedicated commercial authorization boundary. No production migration is approved by this audit.


## Owner-owned premium modules and optional paid add-ons (approved 2026-12-17)

The platform owner retains ownership and control of all Maaref-created intellectual property, proprietary modules, operating workflows, and product integrations. A customer buying a Maaref-branded or white-label licensed copy receives only the contracted right to use the licensed product and entitlements; the customer does not acquire source-code ownership, platform ownership, or rights to redistribute modules unless a separate written agreement explicitly grants them.

The commercial catalog must distinguish:
- **Core/base license:** the explicitly defined essential features included in the purchased Maaref edition.
- **Optional paid modules:** owner-developed capabilities that are not automatically included in the base license and can be purchased separately or through a bundle.
- **Deferred/parked modules:** planned capabilities whose designs and code are retained under Maaref ownership, but which remain unavailable for customer activation until implementation, security review, and release approval are complete.
- **Internal-only capabilities:** platform-owner tools and operational capabilities that are not customer products and must never be exposed through ordinary tenant entitlements.

Initial candidate optional modules (catalog names are provisional and must be confirmed before public sale):
- **Maaref Ambassador (سفير معارف):** ambassador/referral acquisition, campaign, attribution, and reward-management capabilities.
- **Qafla (قفلة):** a separately governed sales/CRM and customer-conversation automation product/integration. Keep its existing product identity, data boundary, permissions, and secrets separate; do not merge its tenant data or grant its internal controls to Maaref tenants. Any commercial offer must be a licensed integration or separately licensed product with explicit scope.
- **Private delivery-company operations:** optional company-specific delivery management, dispatch, courier workforce, coverage zones, schedules, service levels, and operational dashboards, beyond whatever basic delivery capability is included in a base restaurant package.
- **Additional deferred marketplace/service sectors and specialized workflows:** retained as owner-controlled modules and activated only when implemented and licensed.
- Further proprietary tools/features can be added to the catalog without changing the core application or granting them to every tenant by default.

### Entitlement and activation rules

- Represent each sellable capability with a stable module/product identifier, version, dependencies, plan eligibility, limits, status, and owner-controlled availability.
- Each tenant license stores a snapshot of purchased modules, effective dates, limits, price, and contract terms. A module can be enabled only by a valid owner-authorized license or a reseller grant within explicitly assigned authority.
- The platform owner alone controls whether a module is generally available, which reseller may sell it, permitted discounts, trial periods, tenant quotas, and whether it is included in a bundle.
- Resellers may offer only the modules and bundles explicitly assigned to them. They cannot enable a module, increase limits, alter dependencies, or extend a license outside their delegated scope.
- Tenant admins can configure the licensed module within its permissions and limits; they cannot self-enable paid modules or view internal owner-only controls.
- Enforce module gates in server-side authorization, database policies/RPCs, and backend workflows, not just by hiding navigation items.
- Keep module data and permissions isolated by tenant. Cross-module integrations must use explicit, audited interfaces and least-privilege service permissions.
- License expiry, suspension, downgrade, or cancellation must follow a defined grace and data-retention policy. Do not silently delete customer data or historical records when a module is disabled.
- Preserve dormant/deferred code and designs. Do not delete or repurpose them merely because they are not in the first commercial release.
- Record every activation, deactivation, plan change, reseller grant, quota change, and override in an append-only commercial audit trail.

### Commercial packaging

The owner may sell an optional module:
1. As a standalone add-on where technically independent and safe.
2. As part of a higher-tier plan.
3. As part of a bundle combining multiple licensed modules.
4. As a separately licensed product/integration where it has its own application and data boundary (for example, Qafla).

The catalog must clearly distinguish "planned", "in development", "pilot", and "available" status. Only "available" modules that have passed implementation, security, and operational testing may be sold as ready-to-use. Do not advertise a planned module as a working feature.

### Protection of Maaref's core

Optional modules must not destabilize the existing Maaref core. Build and release modules behind explicit entitlements and isolated integration boundaries. Regression-test core customer, provider, restaurant, courier, supervisor, support, bus, notifications, and deferred marketplace flows whenever a module changes. No module or commercial feature is merged into production without owner approval.


## Customer-requested custom development and bespoke modules (approved 2026-12-17)

Maaref must support a formal custom-development service in addition to selling existing catalog products. A customer or authorized reseller may request a capability, workflow, integration, report, or standalone system that does not currently exist in the Maaref catalog. The request is an intake for evaluation, not an automatic promise that the feature exists or will be built.

### Request-to-delivery lifecycle

1. **Submitted:** customer describes the business problem, desired outcome, affected users/branches, priority, examples, and optional attachments.
2. **Under review:** Maaref product/technical staff assess feasibility, security, dependencies, reuse potential, and impact on existing Maaref core and other tenants.
3. **Needs clarification:** request is returned with specific questions or missing requirements.
4. **Quoted:** Maaref issues a written scope, deliverables, exclusions, price, estimated schedule, acceptance criteria, support/maintenance terms, and proposed IP/license model.
5. **Awaiting approval:** no billable implementation work begins until the authorized customer accepts the quote and applicable agreement.
6. **Approved / in development:** work is tracked as a separate project with milestones, change requests, and owner approvals.
7. **Testing / customer acceptance:** the change is tested in an isolated development or staging environment; tenant isolation, permissions, security, performance, and regression behavior are checked. Customer acceptance is recorded against the agreed criteria.
8. **Delivered / licensed:** deployment and activation occur only under the agreed release and license process.
9. **Rejected / deferred / cancelled:** retain the decision and reason in the request history; do not silently erase the request.

### Custom-development categories and ownership

Every accepted request must be classified before work starts:

- **Tenant-specific configuration:** achieved using existing supported settings; no new proprietary code is necessarily required.
- **Reusable Maaref module:** a new capability intended for possible reuse and inclusion in the owner-controlled catalog.
- **Customer-exclusive deliverable:** exclusivity or transfer of intellectual-property rights applies only when explicitly negotiated, priced, and stated in a signed agreement.
- **Standalone product or integration:** a separately scoped product/service with its own deployment, data, security, and licensing boundaries where appropriate.

Unless a signed agreement expressly states otherwise, Maaref retains ownership of its pre-existing platform, reusable components, generic improvements, tools, and underlying intellectual property. A customer receives the usage rights expressly granted in the agreement. Customer-exclusive rights, source-code delivery, assignment, or restrictions on reuse must be explicit contractual terms and must not be inferred from payment alone. Customer confidential information and customer-owned materials must be protected and handled according to the agreement.

### Commercial and operational controls

- Each request receives a stable request ID, submitting tenant/reseller, requester, timestamps, status history, priority, attachments metadata, scope version, quote version, approvals, project link, and delivery record.
- Quotes must snapshot price, currency, scope, exclusions, estimated timeline, milestones, acceptance criteria, support/maintenance, hosting/integration costs, and IP/license terms.
- Changes beyond the accepted scope require a documented change request and customer approval, including any price or schedule adjustment.
- The platform owner controls approval, pricing authority, discounts, assignment, delivery priority, and whether a reusable result is eligible for the public catalog.
- Resellers may submit requests for their own downstream customers, but may not promise delivery, set unauthorized prices, grant IP rights, or approve work on behalf of Maaref unless explicitly delegated.
- Custom work must not bypass product entitlements, tenant isolation, audit logging, security review, or release controls.
- Prefer configuration and reusable modules over customer-specific forks when practical. Where a fork or isolated deployment is necessary, document its maintenance, upgrade, security, and support consequences.
- Do not introduce a customer-requested change directly into production or the shared core without code review, regression tests, release approval, and a rollback plan.
- Declining or postponing a request must not affect the customer's existing Maaref services or license.

### Required portal surfaces and reporting

- Customer portal: submit a request, describe the need, attach supporting material, view status, ask/answer clarifying questions, review and accept/reject quotes, approve change requests, and confirm acceptance.
- Reseller portal: submit and track requests for authorized downstream tenants, with visibility restricted to its own accounts.
- Platform-owner portal: triage requests, request clarification, estimate effort, issue/revise quotes, approve/reject, assign delivery, manage milestones, record acceptance, and decide catalog eligibility.
- Audit/reporting: retain append-only events for status changes, quote revisions, approvals, scope changes, assignments, delivery, activation, and customer acceptance.

This capability is an approved architectural requirement only. It is not implemented or available for customer use until the request workflow, authorization, storage, notifications, quote approvals, and audit controls are built and tested.


## First custom-development implementation slice (2026-12-17)

The following first-slice files are committed on `feature/maaref-commercial-platform`:

- `custom-development.html`: customer request intake, organization selection, request history, quote review/decision, and customer-visible discussion.
- `custom-development-admin.html`: separate platform-owner request queue, status management, quote creation, and customer/internal discussion.
- `custom-development.js`: shared Supabase client workflow for the two pages. Authorization is expected to be enforced by database RLS; UI visibility is not treated as a security boundary.
- `supabase/migrations/20261217160000_custom_development_requests.sql`: isolated, prefixed public tables for requests, immutable quote versions, one customer decision per quote, comments, and append-only audit events. RLS is enabled on every table; platform-owner actions use the existing private platform-admin helper, and customer access is scoped through existing organization membership helpers.
- Customer and platform-owner navigation links were added to `customer.html` and `admin.html` respectively.

### Implementation boundary and release status

- These files exist only on the feature branch. They are not merged to `main` and are not deployed.
- The migration is a repository artifact only. It has **not** been applied to the active Supabase production project.
- No live database tables, RLS policies, or production data were changed.
- JavaScript syntax was checked successfully. Browser end-to-end behavior, actual role-based RLS behavior, quote/decision flows, and SQL migration execution remain unverified.
- Before release, apply the migration only to an isolated Supabase development branch or disposable test project, run the QA matrix, inspect Supabase security/performance issues, and complete cross-tenant and non-admin denial tests.
- File attachments, reseller-originated requests, formal contract/signature capture, payment collection, and deployment automation are intentionally not part of this first slice.


## Commercial catalog/licensing schema scaffold (2026-12-17)

A first isolated database scaffold now exists at `supabase/migrations/20261217180000_commercial_catalog_licensing_foundation.sql` on the feature branch only. It creates the `commercial` schema and initial product, plan, entitlement, reseller, reseller-grant, business-tenant, license, and audit tables. It does not repurpose the live organization model; an optional mapping reference is explicit and nullable.

Security is intentionally fail-closed: RLS is enabled on every new table, no permissive policies or API grants are included, and the schema is not yet an operational API. Audit triggers record changes to catalog, reseller, tenant, license, and entitlement records; direct audit-log update/delete is rejected. This is a foundation, not a complete commercial workflow.

Still required before any use:
- dedicated platform-owner, reseller, and tenant authorization RPCs/policies;
- server-side quota and product-grant enforcement;
- immutable license and historical collection snapshots;
- invoice, collection-event, commission and settlement ledgers;
- automated SQL/RLS tests and isolated database validation;
- explicit review of the optional operational-organization mapping.

The migration has not been applied to Supabase, and no deployment or merge to `main` has occurred.


## Direct-company portal — first implementation slice

Implementation branch: `feature/maaref-commercial-platform`.

The first customer-facing company portal slice now includes:

- `company.html` / `company.js`: authenticated company dashboard, active-company selector, commercial license summary, brand preview, profile controls, and team-workspace navigation.
- `commercial.tenant_branding`: isolated tenant branding record for brand name, HTTPS logo URL, primary/accent colors, public slug, custom domain request state, and a public-publishing switch.
- `commercial_tenant_dashboard(uuid)`: selected-tenant dashboard RPC, scoped to the signed-in active owner/admin membership and owner-granted `tenant.view_dashboard`.
- `commercial_tenant_update_branding(uuid,text,text,text,text,text,text)`: owner-only branding RPC, gated by `tenant.manage_profile`, with audit history. Custom domains remain pending verification; public publishing is deliberately forced off.
- Owner permissions `tenant.view_dashboard` and `tenant.manage_profile` are now marked as implemented in the owner permission editor.

Important scope boundary:

- This is not yet a complete restaurant/delivery operating console.
- Existing operations are keyed to `public.organizations` and `public.memberships`; commercial tenants are a separate ownership/licensing domain.
- A tenant can eventually own multiple operating organizations (restaurant and delivery-company units). The current single `mapped_organization_id` is not sufficient for that model and must not be used to merge multiple businesses.
- The next implementation stage is an explicit tenant-to-organization link model, owner-controlled operating-unit creation, and server-side enforcement of product entitlements for restaurants, branches, orders, delivery dispatch, and courier management. Existing Maaref flows must remain unchanged for non-commercial organizations.
- Public storefront publishing, DNS verification, SSL/domain routing, customer ordering, and operational data access are not enabled by this first slice.

Verification status:

- GitHub branch writes were committed and JavaScript syntax was checked for the new company portal and affected existing scripts.
- Structural SQL checks were added but have not been executed against an isolated database.
- No Supabase migration has been applied; no production database writes, merge to `main`, or deployment were performed.


### Operating-unit bridge and plan entitlements

A second feature-branch slice adds:

- `commercial.tenant_organization_links`, a many-unit bridge from one commercial tenant to multiple existing Maaref operating organizations. A tenant can own separate restaurant and delivery-company organizations; the old single `mapped_organization_id` remains legacy metadata and is not treated as the complete relationship.
- `commercial_tenant_create_operating_unit(...)`, which creates a private, unlisted `public.organizations` record plus an owner/admin membership, links it to the commercial tenant, and records an audit event. The RPC checks active tenant membership, owner-granted capability, active license entitlement, and the plan's per-type unit quota. Tenant-row locking serializes creation to prevent concurrent quota overruns.
- New owner capability keys: `tenant.manage_restaurants` and `tenant.manage_delivery`.
- `commercial_owner_set_plan_entitlement` and `commercial_owner_plan_entitlements`, with an owner-only UI to define immutable plan entitlements such as `restaurants.max` and `delivery_companies.max`.
- The company portal can request creation and list linked restaurant/delivery operating units. Restaurant units link to the existing restaurant workspace; delivery-company operating UI remains a follow-up stage.

A plan entitlement is copied to a license when the license is issued. Editing a plan later does not silently change an existing license; the owner must handle the change through a new/renewed license workflow.
