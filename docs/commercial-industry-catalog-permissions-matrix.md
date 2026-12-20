# Maaref Commercial — Industry Catalog, Workspaces & Permission Matrix

Status: catalog and authorization design; preview implementation only.
Target branch: `feature/maaref-commercial-platform`.
Database: no migration, RLS, grants, RPC, or production provisioning was changed.
Release boundary: do not merge to `main` without separate approval.

## 1. Catalog model

Every tenant is provisioned with independent selections for:
- licensed products (commercial entitlements);
- industry feature flags (active, deferred, pilot, not_included, suspended);
- industry workspaces/pages;
- tenant roles and role-to-page access;
- role-to-action permissions;
- branch/resource/own-record scopes.

A page grant is not an action grant. A user may be allowed to open a bookings page but still be denied approval, cancellation, financial collection, export, or settings changes. Every operation must be checked server-side against authenticated membership, tenant, product license, feature entitlement, role, branch/resource scope, record ownership, and audit policy.

The setup page stores only local browser preview data. It is not a tenant provisioning system and does not grant real authorization.

## 2. Shared workspace baseline for every industry

Each industry receives these common workspaces, filtered by licensed features:
1. Customer/public portal.
2. Business overview and operational dashboard.
3. Branches, locations, service zones and business hours.
4. Catalog/resources/assets and availability.
5. Requests, bookings, orders or work orders.
6. Team, invitations, roles and permissions.
7. Customer/client/member records and consent.
8. Pricing, packages, offers and policies.
9. Invoices, collection and settlements (only if licensed).
10. Notifications, support, complaints and escalation.
11. Reports and analytics.
12. Tenant settings, licenses, audit and export controls.

Shared actions: scoped read, create, update, approve, reject, cancel/close, assign/reassign, staff administration, schedule/resource administration, pricing administration, financial read, collection/settlement, refund approval, report export, settings, role administration, license administration, audit review, complaint escalation. These are separate permissions, not a single broad "manage" permission.

## 3. Industry templates

The feature identifiers and display labels below are the catalog contract. The corresponding pages and roles are configured in `SERVICE_CATALOGS` in `commercial-tenant-control-preview.html`.

### Sports clubs and facilities
Features: branches, facilities, resources, hourly/custom-duration booking, availability, variable pricing, maintenance blocks, recurring memberships, open sessions, team capacity, instant join, captain approval, team privacy, leagues, team registration, individual league applications, player waitlist, league scheduling, fixtures/results, multi-pitch scheduling, notifications, player birth date/age eligibility and guardian consent for players under 17.
Pages: customer booking; club/branch/resource operations; open teams; leagues/tournaments; captain/player portal; player age profile; guardian-consent queue; scouting; refereeing/results/standings; support/reports.
Roles: club owner, operations manager, branch manager, booking agent, team captain, player, guardian (consent-only), league organizer, restricted scout, limited support.
Sensitive actions: age eligibility verification, guardian-consent request and decision, restricted birth-date access. Do not expose a minor's contact details or precise personal data to scouts or public team listings.

### Salons and spas
Features: branches, service catalog/duration/prices, staff skills, staff shifts/leave, chairs/rooms/equipment, booking, waitlist, walk-ins/queue, customer profiles/preferences, packages/memberships, promotions, deposits/cancellation, POS/invoices, reminders, reviews, analytics, customer portal, multi-branch reporting.
Pages: customer service booking; salon dashboard; staff/skills/shifts; resources; waitlist/walk-ins; POS/invoices/deposits; offers/memberships; reports/support.
Roles: salon owner, branch manager, receptionist, service provider, accountant, limited support.
Special actions: assign only qualified staff, manage service buffers, handle queue, redeem memberships, apply deposit/cancellation policy, close POS invoice.

### Clinics and medical centers
Features: branches/departments, doctors/specialties, rooms/devices, schedules, appointments, waitlist, check-in, notifications, labs, radiology, home visits, referrals, pricing/packages, insurance, billing/collection, analytics, family booking, administrative assistant, patient portal, service reviews; pharmacy prescription intake, qualified pharmacy network, pharmacy catalog/availability, prescription fulfillment/shortage routing, consolidated multi-pharmacy pickup and one delivery.
Pages: patient appointment portal; facility/branch dashboard; doctors/specialties; schedules/rooms/devices; reception/waiting; labs/radiology/referrals; home visits; pharmacy/prescription fulfillment; billing/insurance/reports; support/notifications.
Roles: facility owner, administrative manager, branch manager, receptionist, doctor (scheduling-only in this release), lab/radiology operator, pharmacist, accountant, limited support.
Boundary: this product is administrative scheduling and fulfillment only. No diagnoses, clinical records, treatment notes, prescriptions/doses, test results, or clinical imaging records in the initial release. Pharmacy substitution requires pharmacist review and customer approval; no automatic drug substitution.

### Real estate and viewings
Features: offices/branches, projects/areas, property units/attributes, media, availability, viewing appointments, agents, lead capture, matching, follow-ups, offers/contact requests, non-contractual documents, commissions/source attribution, public property portal, notifications, analytics.
Pages: property discovery; property/project administration; unit/availability; viewing calendar; leads/interests; agent allocation/follow-up; offers/commission; reports/support.
Roles: office owner, marketing manager, branch manager, property agent, viewing coordinator, accountant, limited support.
Boundary: viewing appointment is not a sale/rental reservation, contract, title verification, or payment collection. Any brokerage/contract workflow needs separate approval.

### Hotels and serviced apartments
Features: branches/buildings, room types, unit inventory, daily/seasonal rates, availability calendar, stay booking, check-in/out, guest/companion details, housekeeping, maintenance/room blocks, packages/add-ons, deposits/cancellation, invoices/collection, booking channels, reviews, occupancy/revenue analytics, notifications.
Pages: guest booking engine; reception/reservations; rooms/units; check-in/out; housekeeping; maintenance; rates/seasons; invoices/reports/support.
Roles: hotel owner, general manager, reception manager, receptionist, housekeeping supervisor, maintenance, accountant, limited support.
Special actions: room inventory/rate control, guest check-in/out, housekeeping status, room maintenance block, cancellation/deposit approval.

### Event venues and occasions
Features: branches/halls, spaces/capacity, layouts, availability, booking requests/confirmation, event types/packages, day/duration pricing, add-ons, catering, event staff, setup checklists, deposits/cancellation, offer/booking documents, invoices, event calendar, reviews, analytics, notifications.
Pages: venue discovery; venue administration; event calendar/bookings; packages/add-ons; setup/tasks; clients/offers; invoices/collection; reports/support.
Roles: venue owner, operations manager, booking agent, event coordinator, setup lead, accountant, limited support.
Special actions: capacity/layout changes, event plan approval, staffing, setup completion, deposit and booking-document approval.

### Vehicle and equipment rental
Features: branches/pickup locations, asset register, categories/specifications, availability, hourly/daily/custom durations, seasonal/additional pricing, booking, handover/return evidence, before/after inspection, maintenance, deposits/guarantees, rental terms/contracts, extensions/early/late returns, invoices, delivery/pickup, customer profiles, utilization/revenue analytics, notifications.
Pages: customer search/booking; fleet/assets; availability/calendar; handover/inspection; maintenance; contracts/guarantees; invoices/reports/support.
Roles: business owner, branch manager, fleet manager, booking agent, handover officer, maintenance technician, accountant, limited support.
Special actions: asset release/return, condition inspection, maintenance block, deposit/guarantee approval, extension/late-return settlement.

### On-demand delivery and stores (independent product)
Features: customer app, merchant portal, courier app, store-purchase orders, point-to-point delivery, multi-pickup, courier bids/offers, customer offer selection, dispatch/re-dispatch, live tracking, per-pickup proof, drop-off proof, SLA timers/escalation, service zones, chat/support/disputes, merchant/courier settlements/commission, cancellations/returns/exceptions, analytics.
Pages: customer app; merchant portal; courier app; dispatch center; live map/trip operations; support/disputes; settlements; zone configuration/reports.
Roles: delivery owner, operations manager, dispatcher, merchant, courier, limited support, accountant.
Special actions: create order, merchant item availability, bid/offer, choose offer, dispatch, courier accept/reject, location access within active trip policy, pickup/drop-off evidence, return/cancel, settlement.
Boundary: multi-pickup batch is one courier trip with independent pickup evidence for every stop; final delivery cannot close while required pickup stops remain unresolved.

### Restaurants and retail food operations
Features: branches/zones, menu categories/items, modifiers, prices/offers, availability/time-based pause, order intake, kitchen screen, preparation/status, pickup, delivery integration, inventory, staff, POS/invoices, customer preferences/reorders, promotions, reviews, analytics, notifications.
Pages: customer storefront/menu; restaurant orders dashboard; kitchen display; catalog/inventory; branches/service zones; POS/invoices; delivery handoff; reports/support.
Roles: restaurant owner, branch manager, order receptionist, kitchen operator, cashier, inventory manager, limited support.
Product separation: `digital_menu` is a standalone menu/catalog/QR/branding/analytics product; `restaurant_suite` covers restaurant order and kitchen operations; `on_demand_delivery` is a separate courier product; `restaurant_delivery_suite` is an optional bundle, not a prerequisite for a digital menu.

### Transport, buses and trips
Features: transport branches, routes/stops, recurring trip schedules, vehicle fleet/capacity, seat inventory, fares/subscriptions, passenger booking, recurring commutes, driver profiles/approval, driver assignment, driver accept/reject window, live trip location, proximity alerts, passenger count/boarding/alighting, trip states, cancellations/delays, notifications, emergency/support, settlements, reports.
Pages: passenger portal; transport company dashboard; routes/stops; trip schedules/seats; fleet/drivers; live trip map; driver acceptance/timeout; fares/settlements; support/emergency; reports/alerts.
Roles: transport owner, operations manager, trip coordinator, fleet supervisor, driver, booking agent, accountant, limited support.
Special actions: publish route/trip, allocate seats, assign driver/vehicle, driver accept/reject, track active trip, record boarding/alighting, emergency escalation, settlement.

### Education and training
Features: branches/centers, programs/courses/levels, subjects/content, instructors/qualifications, rooms/resources, class schedules, enrollment/subscriptions, cohort capacity, student waitlist, attendance, student profiles, guardian portal/consents where applicable, student portal, fees/installments, invoices, completion certificates, notifications, reviews, analytics.
Pages: student/guardian portal; center dashboard; programs/courses; instructors/schedules; rooms/capacity/attendance; enrollment; fees/invoices; certificates/reviews; support/notifications; reports.
Roles: center owner, academic manager, branch manager, enrollment officer, instructor, attendance supervisor, accountant, student, guardian, limited support.
Special actions: enroll/withdraw, move waitlist, mark attendance, guardian consent, approve fee/installment, issue completion certificate. Do not expose one student's records to another student or unrelated guardian.

### Field-service companies and contractors
Features: branches/service zones, service catalog/specialties, customer requests, site visits/quotations, location/site visits, work orders/projects, crews/technicians/contractors, scheduling, materials/supplies, checklists/quality stages, progress, photos/attachments/proof, customer acceptance, invoices/collection, warranty/aftercare, complaints/rework, ratings, notifications/escalation, crew/cost/productivity reports.
Pages: customer request portal; company/branch dashboard; service catalog/pricing; inspections/quotes; work orders/projects; crew scheduling; materials/checklists; proof/acceptance; invoices/warranty/complaints; reports/support.
Roles: company owner, operations manager, project manager, site supervisor, technician/provider, receptionist, inventory officer, accountant, limited support.
Special actions: quote, create work order, assign crew, issue materials, complete quality checklist, submit proof, accept/reject work, invoice, warranty/rework handling.

## 4. Permission model and defaults

- Default page access: tenant owner only until the tenant owner explicitly grants a page to a role.
- Default action access: tenant owner only; no role receives financial, refund, export, license, user-management, or audit permissions automatically.
- Role names do not imply permission. Every permission is a separate grant.
- Scopes: tenant, selected branches, selected resources/assets, assigned records, own records, and time-limited support case.
- Support access is ticket-bound, least-privilege, time-limited and audited; support is not a hidden super-admin.
- Reseller can configure only tenants/products/limits within the reseller's own grant. It cannot elevate tenant permissions or access tenant operations by default.
- Platform owner controls catalog, plans, product availability and reseller grants; platform operations do not silently confer access to tenant customer data.
- High-risk actions (financial settlement/refund, permission grants, license changes, exports, sensitive minor/guest/patient/customer data) require explicit permission and audit metadata.
- For minors, guardians, medical/pharmacy, transport live location and guest identity, apply purpose limitation and data minimization. Visibility must be restricted to roles that need it.

## 5. Acceptance checklist

For each industry, verify:
1. All catalog features appear in tenant setup and preserve their five license states.
2. All listed pages can be independently granted/revoked by role.
3. All common and industry-specific actions have independent grants.
4. Page access without action permission does not allow mutation.
5. Actions are restricted to tenant, branch, resource and record scope.
6. Product license and feature entitlement are checked independently of role.
7. A suspended/deferred/not-included feature is denied server-side.
8. Cross-tenant and cross-branch reads/writes are denied.
9. Financial, sensitive-data, export, support and permission changes are audited.
10. Customer/public portals cannot access internal dashboards.
11. Industry templates show only relevant modules and fields.
12. Maaref internal operations remain separate from commercial tenant data.

## 6. Current implementation boundary

The preview includes industry-specific feature arrays, page lists, role lists, a role/page matrix, and now a role/action matrix with shared actions plus industry-specific operations. The matrix is configurable in the preview and saved into browser-local draft records when creating a sample tenant.

Not implemented by this UI: real identity/tenant provisioning, durable server-side role grants, RLS policies, trusted RPC authorization, atomic booking/dispatch transactions, real notifications, payment processing, or end-to-end security tests. No production database changes are authorized by this document.
