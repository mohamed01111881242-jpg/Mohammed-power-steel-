# Restaurant and Commercial Products — Release Readiness
Date: 2026-12-29
Working branch: `work/restaurant-commercial-readiness-2026-12-29`
Baseline: `main` (unchanged)

## Restaurant operations currently present in main
- Restaurant login and organization membership lookup.
- Order inbox and preparation states through existing restaurant RPCs.
- Menu item create/edit/pause/delete with price options and add-ons.
- Weekly opening hours.
- Restaurant pickup GPS and delivery-company partner priority.
- Seven-day restaurant metrics and new-order notification hooks.

## Verified gaps before selling restaurant software
1. `restaurant-checkout.html` is deliberately fail-closed: `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`. Do not turn it on until the authoritative historical schema for `restaurant_order_items` and `restaurant_order_operations` is recovered/verified and a single server transaction creates the parent request, item snapshots and delivery handoff.
2. Browser-supplied prices are not an acceptable source of truth. The server must re-read current menu/option/add-on prices and calculate totals.
3. Commercial restaurant tenants are represented through active tenant-to-organization links, while the legacy restaurant dashboard filters memberships by `organizations.account_type='restaurant'`. A safe bridge must verify active tenant, membership, restaurant unit link, license/entitlement, role and branch scope; do not broaden access to every company account.
4. The current main restaurant workspace has no complete owner flow for brand identity, public slug, publish/unpublish, branch menus and QR generation.
5. Verify public storefront fields: only explicitly public restaurant contact data may be returned; never expose owner/private phone, internal IDs, staff or customer data.
6. Validate delivery handoff, status history, duplicate retries, notification delivery and tenant/branch isolation end-to-end.

## First commercial product
**Digital menu** remains the first revenue priority, but it is not approved for paid/public launch yet. The commercial backend review found the product lifecycle as `in_development`, with no active plans, tenants or licenses at the time of that audit. The studio's plan/license draft registry uses browser `localStorage`; it is not the source of truth and must not be represented as real licensing.

Minimum first-sale scope:
- Arabic-first public menu link, restaurant branding, categories/items/photos/prices.
- Owner dashboard to edit and publish.
- QR per published menu/branch, tested on real phones.
- Server-side tenant and branch isolation, entitlement enforcement, audit trail and support route.
- A working backup/recovery and a controlled pilot.

Keep ordering, payment processing, POS, automated WhatsApp, custom domains and advanced analytics out of the first sale unless each is separately implemented and tested. No electronic payment is enabled.

## Other commercial products — do not sell as live yet
- On-demand delivery / Marsoul: product design and preview exist; live dispatch, courier background GPS/notifications, merchant lifecycle, proof-of-delivery and settlement need end-to-end proof.
- Medical administration: administrative workflows only; clinical records/diagnosis are excluded from the first release.
- Pharmacy fulfillment: requires regulated prescription handling, pharmacist/customer approvals and privacy controls; not ready for sale.
- Salon management: requires verified resource/staff scheduling, overlap prevention and tenant tests.
- Booking engine (sports, hotels, venues, property viewings and rentals): requires server-side availability, atomic capacity/overlap control, price snapshots, cancellation and tenant isolation.

## Commercial rules still requiring owner approval
- Do not invent package prices, branch/staff quotas, free-trial duration, reseller margin or payment/collection terms.
- Do not change a product lifecycle to pilot/available or issue a real license until the relevant release gate and approved plan terms are in place.
- Do not make company creation in a local preview look like a real tenant. The current company wizard's local save is a draft only.
- Direct companies and reseller companies must remain separate, with tenant-scoped access and auditable reseller grants.

## Work completed in this branch
- Added a live, read-only restaurant readiness checklist to the restaurant dashboard. It reflects menu items, weekly hours, pickup GPS and active linked delivery companies.
- The checklist explicitly states that public publishing, QR, commercial licensing and online checkout are not verified by those checks.
- Added a GitHub Actions workflow to syntax-check the inline restaurant JavaScript and assert that checkout remains fail-closed.

## Next implementation gates
1. Recover authoritative restaurant order schema source; do not invent replacement SQL.
2. Implement and test atomic, server-priced, idempotent checkout in disposable PostgreSQL.
3. Complete commercial tenant/restaurant linking and owner publication/QR flow with tenant/branch authorization.
4. Run synthetic browser end-to-end tests and real-phone QR tests.
5. Confirm product plan terms with the platform owner; only then enable pilot/license issuance.
6. Complete one product at a time; the digital menu is first.

## Safety
No production database writes, DDL, migrations, payments, paid infrastructure, or changes to `main` were performed. This branch is a working branch and not a release.
