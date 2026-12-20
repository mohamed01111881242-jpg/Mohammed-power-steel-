# Sports Facility Pilot — Company Setup & End-to-End Test Runbook

**Status:** controlled pilot specification; not a created production tenant.  
**Branch:** `feature/maaref-commercial-platform`  
**Product:** `booking_management` with `booking.template.sports`  
**Pilot tenant display name:** شركة ملاعب معارف التجريبية  
**Suggested tenant slug:** `maaref-sports-pilot` (reserve/check uniqueness before any real creation)  
**Suggested first branch:** فرع العبور التجريبي  
**Environment:** isolated test/staging only; no real customers, real payment collection, or real minors' data.

## 1. Decision and boundaries

Use this as the first end-to-end commercial tenant pilot for the shared booking engine. It is a commercial customer company, not a Maaref-owned sports operation. Its bookings, players, staff, facilities, reports, notifications, and audit records must remain separate from Maaref internal operations and every other commercial tenant.

The pilot validates the sports template only. The shared booking engine remains reusable for salons, clinics (administrative scheduling only), real estate viewings, hotels, venues, and rentals. Mersal-style delivery remains a separate licensed product and is not folded into sports bookings.

**No production tenant is created by this document.** No Supabase schema, migration, RLS, RPC, grant, Firebase credential, secret, or production record is changed or authorized here. First complete the UI/test fixture and review the backend tenant-creation/security flow; then obtain explicit approval before any persistent tenant creation or backend change.

## 2. Pilot company profile

| Field | Controlled test value |
|---|---|
| Company | شركة ملاعب معارف التجريبية |
| Activity | إدارة ملاعب كرة القدم والحجوزات الرياضية |
| Product/license | نظام معارف للحجوزات — قالب الملاعب |
| Trial state | Pilot / controlled test |
| Branch 1 | فرع العبور التجريبي |
| Resources | ملعب سباعي رئيسي، ملعب خماسي فرعي |
| Time zone | Africa/Cairo |
| Currency | EGP |
| Public booking page | Disabled until tenant isolation and public-field review pass |
| Payments | Offline/manual test ledger only; no gateway or real collection |
| Notifications | Test channel only; no live customer pushes |
| Staff | Owner, branch manager, booking desk |
| Test users | Synthetic accounts only |

Use synthetic names and addresses in all fixtures. Never put real identity documents, personal phone numbers, or real child data in the pilot.

## 3. Product configuration

Enable only the sports booking capabilities required for the pilot:
- Sports template and branch/resource management.
- Weekly opening hours, special closures, and maintenance blocks.
- Hourly booking, configurable duration, peak/off-peak prices.
- Pending confirmation and confirmed bookings.
- Booking calendar, status history, cancellation/reschedule, and manual payment status.
- Public discovery and public booking remain disabled until security checks pass.
- Open-play/team formation can be enabled in a separate test phase after core bookings pass.
- Tournament/league operations, scouts, academy workflows, and player profiles remain a separate phase; do not let them block the core venue-booking acceptance.

Every entitlement must be enforced server-side when backend implementation is approved. Hiding a button is not authorization.

## 4. Roles and scopes

| Role | Allowed pilot scope | Explicitly denied by default |
|---|---|---|
| Tenant owner | This tenant, all its branches, licenses and team | Other tenants and platform-owner controls |
| Tenant administrator | Configured tenant operations | Ownership transfer and platform billing |
| Branch manager | Assigned branch, resources, schedules and bookings | Other branches and tenant-wide license controls |
| Booking desk/reception | View/create/update bookings and customer contact within assigned branch | License, role grants, finance configuration |
| Accountant (optional phase) | Manual payment/deposit/refund ledger and financial reports | Player private notes and role administration |
| Customer/player | Own profile, own bookings and permitted public sessions | Other customers' private data and staff controls |
| Team captain/organizer (phase 2) | Own session/team and join requests | Venue configuration and other teams' private records |
| Guardian (phase 2) | Linked minor's consent and permitted participation details | Editing results or accessing unrelated players |

Test branch scope with two branches/users before accepting multi-branch behavior. Staff cannot elevate their own role or scope.

## 5. Core booking test journey

1. Owner configures the pilot tenant and first branch.
2. Owner creates two resources with distinct capacity, working hours, and prices.
3. Branch manager configures weekly availability and one maintenance closure.
4. Customer searches available dates and selects a resource, duration, and slot.
5. Server recalculates availability and price; client-submitted price is never trusted.
6. Booking is created in the configured initial state (pending or confirmed according to tenant policy).
7. Authorized booking desk sees the booking; unauthorized branch staff do not.
8. Staff confirms, rejects, reschedules, or cancels using allowed transitions.
9. Customer sees the authoritative updated status.
10. Manual payment status is recorded separately from booking status.
11. Audit history records each privileged change and actor.
12. Reports reconcile booking count, utilization, cancellation, no-show, and manually recorded receipts.

## 6. Required negative and concurrency tests

- Two customers submit the same exclusive resource/time concurrently: only one can succeed.
- Overlapping durations (e.g. 90-minute booking against a later one-hour request) are rejected.
- A booking outside working hours or during maintenance/closure is rejected.
- Inactive resource, disabled entitlement, or expired license blocks server-side creation.
- Client changes tenant, branch, resource, price, booking ID, or status in request payload: unauthorized change is denied.
- Branch A staff cannot read or mutate Branch B bookings.
- Tenant A cannot read or mutate Tenant B customers, resources, schedules, bookings, receipts, exports, or audit records.
- Revoked staff membership is denied on the next server request.
- Duplicate submission/retry does not create duplicate bookings or charges.
- Cancellation/reschedule preserves the original price/policy snapshot and status history.
- Public endpoints expose only explicitly public business/resource/availability data, never staff lists, private notes, customer contacts, or internal finance records.

**Stop-ship:** any cross-tenant or cross-branch data leak, double booking, unauthorized state transition, or duplicate financial record.

## 7. Sports community phase — after core booking passes

Enable the optional "العب مع فريق" feature in a separate controlled phase:
- Create a session linked to a valid facility booking, resource, tenant, branch, organizer, date/time and duration.
- Configure team format, number of teams, players per team, vacancies, join policy, and price allocation.
- Test both instant join and captain approval as separate policies.
- Concurrent requests for the last vacancy must not exceed capacity.
- Private/invite-only sessions must never appear in public discovery.
- Public views expose approved display name/avatar and roster counts only, not phone numbers or private profiles.
- Withdrawal/rejection reopens a vacancy only under the configured cutoff and audit policy.

### Minors and safeguarding
- Capture date of birth only when necessary and restrict access to it.
- Anyone under 17 requires verified guardian consent before participation.
- Participation, photo/media publication, and sharing a profile with a scout require separate purpose-specific consents.
- No public discovery of identifiable minor profiles and no direct scout access without verified organization, purpose, and guardian consent.
- Guardian can review and withdraw applicable consent; record who consented, for which purpose, and when.
- Never use real minors' data in this pilot; use synthetic test identities and age bands.

## 8. Notifications and Android app validation

The venue owner/manager app and player/customer app must be treated as distinct role experiences. Do not publish an internal supervisor/admin APK publicly.

Before acceptance:
- Verify APK bytes, SHA-256, embedded application ID, manifest permissions, signing certificate and version.
- Install on a physical Android device and confirm correct role entry screen.
- Sign in and resolve tenant membership/role from the trusted backend.
- Test foreground, background and terminated-app push delivery using FCM.
- Verify notification deep links open only the authorized tenant/booking.
- Verify a user cannot receive another tenant's notifications.
- Verify logout/account switching invalidates or safely reassigns device token.
- Local notifications alone do not pass the FCM gate.

No live push is sent as part of this specification.

## 9. Acceptance evidence

Record for every test: test ID, environment, app/build version, synthetic role/account label, tenant/branch scope, timestamp, expected result, actual result, response status, and reviewer. Do not record passwords, access tokens, real phone numbers, FCM secrets, or unnecessary personal data.

### Go / no-go gates
- [ ] Pilot tenant is created only after explicit approval through the authorized backend owner flow.
- [ ] Owner authentication and owner membership are verified.
- [ ] Staff invitation, scope assignment, revocation, and server-side enforcement pass.
- [ ] Tenant and branch isolation pass via UI and direct API/RPC.
- [ ] Resource schedules, closures, timezone, pricing and availability pass.
- [ ] Concurrent booking and overlap tests pass.
- [ ] Complete booking lifecycle persists server-side with audit history.
- [ ] Manual payment ledger reconciles without implying payment gateway integration.
- [ ] Sports team/open-play capacity and consent tests pass (phase 2).
- [ ] APK binary and physical-device tests pass.
- [ ] FCM token registration and background/terminated delivery pass.
- [ ] Backup, support access, incident and recovery procedures are reviewed.

**Commercial launch is NO-GO until every critical gate is evidenced.** A local browser demo, green workflow, APK download, or screenshot is not proof of server-side operation.

## 10. Current implementation boundary

Existing pages such as `sports-company-dashboard-preview.html` and `commercial-youth-sports-roles-preview.html` are browser previews with local/demo data. They are useful for UX walkthroughs only; they do not create a tenant, persist bookings to the backend, enforce membership/RLS, or send real push notifications. This runbook turns the sports company into a defined, testable pilot instead of treating those previews as production functionality.
