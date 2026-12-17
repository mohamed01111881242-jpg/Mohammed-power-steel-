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

## Sellable product catalog

The commercial catalog must support independently licensed products as well as bundles. Initial product identifiers:

- `restaurant_delivery`: restaurant operations plus delivery management.
- `digital_menu`: standalone electronic restaurant menu product, independently sellable without purchasing restaurant operations or delivery.
- `restaurant_suite`: optional bundle combining `digital_menu` with restaurant order/operations management.
- `restaurant_delivery_suite`: optional bundle combining menu, restaurant operations, and delivery management.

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
