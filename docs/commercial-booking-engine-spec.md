# Maaref Commercial Booking & Appointment System

Status: approved product direction; design specification only.
Target branch: feature/maaref-commercial-platform
Database status: no migration applied; this document does not authorize schema changes, deployment, or merge to main.

## Product decision

Create one independently licensed catalog product, `booking_management`, named "نظام معارف للحجوزات وإدارة المواعيد". It is a shared booking engine with activity templates. Do not create a separate engine for every industry. Templates configure labels, resource types, booking rules, forms, and dashboard modules.

This commercial product is separate from Maaref's internal bus, restaurant, courier, and marketplace operations. A tenant's booking data belongs only to that commercial tenant and must never be mixed with Maaref-owned operating assets.

## Supported templates

- Sports facilities: football pitches, courts, halls; hourly slots, variable prices by day/time, recurring memberships, maintenance blocks, tournaments.
- Salons and beauty: services and duration, staff calendars, staff skills, buffers, multiple services in one visit, customer visit history and reminders.
- Clinics: doctors, specialties, rooms, appointment duration, follow-up slots, branch schedules, intake forms. Clinical records, diagnoses, prescriptions, and medical files are explicitly outside the generic booking engine and require a separately reviewed protected clinical product.
- Real estate: properties/units, availability state, viewing appointments, agent calendars, lead follow-up. Viewing appointments must be distinguished from reserving a property or collecting a deposit for a sale/rental.
- Hotels and serviced apartments: rooms/units, date ranges, occupancy, seasonal rates, check-in/out rules, cancellation policies.
- Event venues: halls/resources, event date/time ranges, capacity, packages, add-ons, deposits, cancellation terms.
- Equipment and vehicle rental: rentable assets, pickup/return windows, quantity, condition/maintenance blocks, deposits and late-return rules.

## Shared booking engine

Core concepts:
1. Tenant and branch: strict tenant isolation, multiple licensed branches and branch-level staff scopes.
2. Resource: anything that can be booked (pitch, doctor, employee, room, property viewing slot, hall, vehicle, equipment).
3. Service: bookable offering with duration, price, preparation/buffer time, eligible resources and optional add-ons.
4. Availability: weekly working hours, exceptions, holidays, closures, maintenance and staff/resource schedules.
5. Slot/availability calculation: timezone-aware intervals, configurable slot increments, capacity and overlap prevention.
6. Booking: customer, branch, service/resource, start/end, status, source, notes, price snapshot and audit history.
7. Pricing: fixed, hourly, duration-based, date/season/time-based, staff/resource-specific, packages and discounts.
8. Deposits and payment status: optional booking deposit, offline payment recording and refund/cancellation tracking; no payment gateway assumed.
9. Customer records: contact details, booking history, consent and communication preferences.
10. Notifications: in-app/email first where configured; SMS/WhatsApp only through an authorized integration, never implied.
11. Public booking page: mobile-first, branded per tenant, branch selection, service/resource selection, available times, customer details and confirmation.
12. Reporting: bookings, occupancy/utilization, cancellations, no-shows, revenue snapshots and staff/resource performance.

## Company portal navigation

- Overview: today's bookings, pending confirmations, utilization, cancellations and quick actions.
- Bookings: calendar/day/week/list, filters, create/edit/reschedule/cancel, status history.
- Branches and locations: addresses, maps, operating hours and branch-specific configuration.
- Resources: add/manage resources and their capacity, schedules and availability.
- Services and packages: descriptions, durations, prices, add-ons and eligibility rules.
- Availability: recurring schedules, holidays, exceptions, buffers and maintenance.
- Customers: profiles, history, notes and consent.
- Team: invite staff, assign roles, branches, resources and schedules.
- Pricing and deposits: rate rules, discounts, deposits, offline collection and refund records.
- Public page and branding: logo, colors, booking URL, policies and customer-facing form fields.
- Reports: occupancy, revenue snapshots, cancellations and staff/resource performance.
- Settings and audit: timezone, booking rules, cancellation windows, data export and audit trail.

Template-specific modules appear only when licensed and relevant. A clinic must not see sports-court settings; a salon must not see hotel check-in settings.

## Roles and permission scopes

- Tenant owner: full tenant control, licenses, billing visibility, team and all branches.
- Tenant administrator: operational and configuration control, excluding ownership transfer and platform billing controls unless explicitly granted.
- Branch manager: only assigned branches; manage bookings, resources, schedules and branch team.
- Booking manager/reception: view/create/update bookings and customer contact details within assigned branches; no license, finance configuration or team-permission administration by default.
- Resource/staff member: own schedule and assigned bookings only; no other staff/customer records unless explicitly allowed.
- Accountant: payment/deposit/refund records and financial reports; no clinical or private service notes by default.
- Marketing: public page, offers and campaign data; no private customer notes.
- Viewer/auditor: read-only within assigned scope.

Permissions must be granular and enforced server-side, not only hidden in the interface. Scope dimensions: tenant, branch, resource, and optionally own records. Every privileged action is audited.

## Suggested license entitlements (owner-configurable, not fixed prices)

- `booking.branches.max`
- `booking.resources.max`
- `booking.staff.max`
- `booking.monthly_bookings.max`
- `booking.public_page.enabled`
- `booking.multibranch.enabled`
- `booking.recurring.enabled`
- `booking.packages.enabled`
- `booking.deposits.enabled`
- `booking.advanced_pricing.enabled`
- `booking.reminders.enabled`
- `booking.reports.advanced`
- `booking.custom_domain.enabled`
- `booking.template.sports`, `booking.template.salon`, `booking.template.clinic`, `booking.template.real_estate`, `booking.template.hotel`, `booking.template.venue`, `booking.template.rental`

Plans, prices, trial periods, reseller eligibility, limits, and feature grants remain controlled by the platform owner. Do not hard-code prices or allow resellers to grant entitlements they do not hold.

## Critical booking rules

- Prevent double booking with database-enforced transactional conflict checks, not client-side checks alone.
- Use explicit timezone per tenant/branch and store timestamps consistently.
- Support configurable pending-confirmation, confirmed, checked-in/in-progress, completed, cancelled, rejected, no-show, and expired states; templates may use a subset.
- Preserve immutable price and policy snapshots on each booking.
- Keep booking cancellation, reschedule, deposit and refund histories.
- Do not auto-confirm or auto-charge unless a tenant explicitly enables a supported workflow.
- Do not expose exact private customer data to unauthorized staff.
- Do not equate an appointment with a paid reservation, property sale, or rental contract.

## Delivery phases

1. Catalog and tenant experience design: product card, template selection, navigation and demo-only screens.
2. Authorization and entitlement design: role matrix, branch/resource scopes, owner-controlled plans and reseller grants.
3. Database design review: tables, constraints, indexes, RLS, trusted RPCs, audit and tests. Requires separate explicit approval before any migration.
4. Booking engine implementation and automated conflict/security tests.
5. Customer booking page and tenant operations UI.
6. Template pilots: sports and salon first; then clinic (non-clinical scheduling only), real estate viewing, hotel, venue and rental.
7. Operational pilot, monitoring, support playbooks and release approval.

## Acceptance criteria

- One tenant cannot read or mutate another tenant's bookings, customers, resources, staff, or schedules.
- Staff access is limited by assigned role and branch/resource scope.
- Concurrent attempts for the same exclusive resource/time cannot both succeed.
- Availability respects timezone, working hours, exceptions, buffers, capacity and maintenance.
- Price and policy snapshots remain stable after later catalog edits.
- A public customer can complete a booking without seeing internal tenant controls.
- Each template displays only its relevant fields and rules.
- Maaref internal operations remain unaffected.
- No production migration, deployment, or merge to main occurs without separate approval.
