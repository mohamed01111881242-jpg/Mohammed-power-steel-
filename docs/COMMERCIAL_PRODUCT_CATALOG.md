# Maaref Commercial Product Catalog

Status: Approved product direction
Scope: Commercial tenants, direct clients, and reseller-managed clients only.
Isolation: This catalog is separate from the core Maaref launch and must not delay or alter its restaurant, delivery, and bus-booking release.

## 1. Product model

Maaref offers configurable, independently rentable or sellable software products. Each product has:
- A shared platform foundation for tenant identity, authentication, memberships, roles, audit, notifications, domains, branding, and subscription/entitlement management.
- Activity-specific modules, workflows, records, validation rules, and permissions.
- Tenant-level data isolation. A tenant must never read or mutate another tenant's records. Reseller access is limited to explicitly assigned client tenants and delegated permissions.
- Optional integrations with Maaref core through documented interfaces only. Do not couple commercial tenant data to core Maaref operational tables.
- A configurable product listing with description, included features, optional add-ons, demo/request-to-rent/request-to-buy actions, and lifecycle status.

The catalog must be data-driven so the platform owner can add, edit, publish, pause, and retire product offerings from the owner console without rebuilding the platform. Adding a catalog entry does not automatically create a production-ready application module; each module must pass its own acceptance tests before being offered as operational.

## 2. Approved product families

### A. Property and real-estate bookings
- Property, unit, land, office, and commercial-space listings.
- Availability and listing status, media, specifications, and document records.
- Viewing appointments, broker/client management, inquiries, offers, negotiation history, and commission tracking.
- Branch/team assignment and lead follow-up.

### B. Medical clinics and healthcare appointments
- Provider profiles, specialties, branches, clinic schedules, appointment slots, queues, and reminders.
- Patient registration and visit/appointment history with strict role-based access.
- Reception, clinician, and administrator workspaces.
- Sensitive health information requires a separate privacy/security review, minimum-necessary access, retention policy, and applicable legal compliance before activation. Do not market this module as compliant until verified.

### C. Education and training
- Courses, cohorts, classes, instructors, rooms, timetables, enrollment, attendance, assessments, and certificates.
- Student/guardian/instructor/admin roles and communication.
- Optional learning-content and online-session integrations.

### D. Hotels and serviced apartments
- Properties, room/unit inventory, availability calendars, seasonal pricing, reservations, check-in/check-out, housekeeping, maintenance, and occupancy reports.
- Branch and staff permissions; optional channel integrations.

### E. Venues, halls, and events
- Venue/room inventory, date/time availability, packages, add-on services, quotations, reservations, contracts, deposits, event schedules, and staffing.

### F. Salons, beauty, and spa
- Service catalog, staff skills, appointment duration, schedules, customer profiles, packages/memberships, offers, reminders, and branch reporting.

### G. Vehicle and equipment rental
- Vehicle/equipment inventory, availability, rental periods, pricing, reservations, handover/return checklists, contracts, deposits, maintenance, and incident records.
- Document and identity handling requires an explicit privacy and retention design.

### H. Sports clubs and facilities
- Courts/fields/venues, hourly slots, memberships, subscriptions, classes, coaches, attendance, tournaments, and booking rules.

### I. Maintenance and field-service companies
- Service catalog, service areas, customer requests, appointments, technician dispatch, job status, checklists, proof of completion, quotations, complaints, and performance reporting.

### J. Restaurants, commerce, and delivery
- Restaurant/store branches, catalogs, options, availability, orders, dispatch, courier workflows, tracking, and customer support.
- This family remains aligned with the existing Maaref commercial on-demand delivery product specification, but remains isolated from core Maaref release scope.

## 3. Cross-product optional add-ons

Add-ons are independently configurable entitlements and may include:
- Branded Android/iOS applications.
- Custom domain and branding.
- Maps, geolocation, and tracking.
- SMS/email/push notifications and appointment reminders.
- AI-assisted inquiry handling and workflow assistance, subject to human oversight and explicit permissions.
- Advanced analytics and exports.
- CRM and follow-up automation.
- Staff scheduling and advanced permission packs.
- Digital contracts, invoices, and document workflows.
- External integrations and customer-requested custom modules.

No price, commission, subscription term, or default paid entitlement is implied by this catalog. The platform owner controls commercial terms and reseller collection methods.

## 4. Catalog and tenant administration

The platform-owner console should support:
- Create/edit/publish/pause/archive catalog products and categories.
- Define product-specific base modules and optional add-ons.
- Maintain feature descriptions, demo availability, eligibility, and release status.
- Create direct tenants and reseller tenants; assign client tenants to resellers.
- Set collection method per reseller/client relationship and approved commercial terms.
- Configure tenant branding and verified custom domains.
- Grant/revoke tenant memberships and scoped support delegation.
- Review customization requests, approve scope, assign implementation, and separately approve release.
- Audit all sensitive administrative actions.

Tenant company consoles should show only their licensed products, enabled features, staff, branches, operational data, support requests, and permitted billing/contract information. Resellers see only assigned clients and explicitly delegated information/actions.

## 5. Product lifecycle and release gates

Catalog status must distinguish at least:
- planned: concept/specification only; not rentable as a working system.
- in_development: module is being built.
- pilot: limited controlled testing; not generally available.
- available: passed acceptance tests and may be offered under approved commercial terms.
- paused / retired: unavailable for new activation.

A product must not be marked available merely because its catalog page exists. Before commercial activation, require:
1. End-to-end tests of the main workflow.
2. Tenant isolation tests across two or more tenants and reseller/client boundaries.
3. Role/permission tests, including support staff restrictions and revocation.
4. Server-side validation of prices, availability, inventory, and state transitions where relevant.
5. Audit coverage for sensitive actions.
6. Backup/restore and data-retention review appropriate to the product.
7. Privacy/security and legal review for sensitive sectors, especially healthcare and identity documents.
8. Mobile-device, notification, and map tests where those features are included.
9. Documented cancellation, refund/deposit, dispute, and collection rules where applicable.
10. Owner approval before publication as generally available.

## 6. Delivery boundaries

- This is an approved commercial product direction and catalog specification, not a claim that all listed products have been implemented.
- Build the shared commercial foundation and catalog administration independently of the core Maaref release.
- Implement and validate each activity module as a separate, staged product.
- Do not apply migrations to production, merge into main, alter Pages/DNS, or activate paid services as part of this specification-only step.

## 7. Release-branch implementation status

The following owner-only catalog foundation has been added on the release branch:
- `supabase/migrations/20261219000800_commercial_product_catalog_admin.sql`: catalog tables, owner-only audited RPCs for categories, products, features, add-ons, product/add-on links, and a release-approval gate.
- `supabase/migrations/20261219000900_commercial_product_catalog_seed_and_read.sql`: seeds the ten approved product families as `planned`, seeds optional add-ons without setting prices, and adds the owner-only catalog read RPC.
- `commercial-catalog.html` and `commercial-catalog.js`: owner catalog management interface for categories, products, core/optional features, add-ons, product/add-on links, and release review.
- `commercial-admin.html`: link to the catalog interface.

All seeded product families are intentionally `planned`; no price, subscription term, or paid entitlement is preselected. The owner interface cannot set a product directly to `available`; the release RPC requires all ten acceptance checks and records an audit/review entry. Changes to a product's features or add-on links return an available product to `in_development`.

Validation status (2026-12-19):
- JavaScript syntax check passed in GitHub Actions.
- Migrations 004–009 for the commercial tenant/catalog foundation were applied successfully to a disposable PostgreSQL 16 service container.
- Integration checks passed for non-owner denial, owner tenant creation, reseller assignment and collection method, scoped member invitation, invitation acceptance by the invited account only, seeded catalog counts, owner-only catalog read RPC, product release approval, and automatic return to `in_development` after a feature change.
- Direct authenticated table reads were denied, and anonymous execution of the owner catalog RPC was verified as unavailable.
- Test workflow: `.github/workflows/test-commercial-catalog-postgres.yml`; test script: `tests/commercial-catalog-postgres.integration.sql`.

Test boundary: this is an isolated PostgreSQL integration harness with minimal `auth.uid()` and platform-owner helper stubs. It validates PostgreSQL migration execution and the listed database behaviors, but it is not a full Supabase Auth/PostgREST/Storage/device test. No migration was applied to Supabase production. The owner page has not been live-tested against a deployed Supabase project. Do not treat the page as production-operational until the remaining full-environment checks and approved release process are completed.


## Company identity and custom-domain workflow (2026-12-19)

- Migration `20261219001000_commercial_tenant_identity_domains.sql` adds trade name, logo URL, brand colors, contact name/phone/WhatsApp/email/address, and company website fields.
- The company identity page is `commercial-identity.html`; company owners and company administrators can edit only tenants where they hold an active membership.
- Custom-domain requests generate a one-time DNS TXT challenge at `_maaref-verification.<hostname>`. The raw challenge is returned once to the authorized company user; only its SHA-256 hash is stored.
- A pending domain is never primary. The `verify-commercial-domain` Edge Function authenticates the caller, checks active tenant ownership, queries DNS-over-HTTPS, compares the TXT challenge hash, and only then invokes the service-role-only finalization RPC.
- A verified domain must still be explicitly selected as primary. The database rejects unverified primary-domain selection.
- Edge Function deployment and secret configuration are not yet completed. No production migration, Edge Function deployment, DNS change, or Pages deployment has been performed.
- Isolated PostgreSQL tests now include identity save, challenge creation, rejection of client-side verification bypass, and primary-domain gating. Final CI result is tracked in the GitHub Actions run for the latest release-branch commit.


## Company logo upload (2026-12-19)

- Company owners/admins can upload PNG, JPEG or WebP logos up to 2 MiB from the identity page; preview is shown before saving the identity.
- Migration `20261219001100_commercial_logo_storage.sql` creates a public-read `commercial-logos` bucket with tenant-folder-scoped upload, replace and delete policies.
- Only active `tenant_owner` or `company_admin` members can modify objects inside their own tenant UUID folder. Object names are restricted to `logo.png`, `logo.jpg`, or `logo.webp`.
- The identity UI renders tenant names and hostnames as text nodes to avoid injecting saved business data as HTML.
- The storage migration is included in the free PostgreSQL integration workflow. It has not been applied to the production Supabase project, and no production storage bucket has been created.
