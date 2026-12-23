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


## Sports team formation and open-play join module

The sports template includes an optional community feature called "العب مع فريق". It lets a customer discover an existing pitch booking that has vacant player places and request or instantly confirm a place in one of its teams. This is a booking submodule, not a separate product.

### Match and team model

- A sports session references one tenant, branch, pitch/resource, date, start time, end time, duration, booking status, price/currency, and organizer.
- A session has a configurable team format (for example 5-a-side, 6-a-side, 7-a-side) and a configurable number of teams. Each team has a target roster size, captain/organizer, roster, vacancies, and join policy.
- Public listing shows: venue and area, date, start time, duration, number of teams, players per team, current roster count per team, vacancies per team and total, price per player or team, and join policy.
- Customer filters include area/branch, day/date, start-time range, duration, format, skill level (optional), gender/mixed policy (only where lawful and explicitly configured), price, and open places.
- A customer selects a specific team and submits a join request. The UI must clearly distinguish "انضمام فوري" from "بانتظار موافقة قائد الفريق".
- Captains/organizers can approve or reject requests, remove a player subject to policy, close recruitment, and optionally invite replacements. Every change is audited.
- When a team reaches its configured capacity, further joins are blocked transactionally. If a member leaves or is removed, a vacancy can reopen according to the cancellation cutoff.
- A booking can have multiple consecutive hours or a custom duration. The displayed end time is calculated from the selected start and duration in the branch timezone.
- Support per-player contribution, full-team payment offline status, and optional deposit later; no payment gateway or automatic charge is assumed.
- Private sessions are invite-only and never appear in public discovery. Public sessions expose only approved display names/avatars and team counts, never phone numbers or private profile data.
- Session visibility, player matching, age restrictions, and safety/reporting rules must be configurable and reviewed before production launch.

### Suggested entitlements

- `booking.sports.open_teams.enabled`
- `booking.sports.teams_per_session.max`
- `booking.sports.players_per_team.max`
- `booking.sports.open_join.enabled`
- `booking.sports.captain_approval.enabled`
- `booking.sports.instant_join.enabled`
- `booking.sports.public_discovery.enabled`
- `booking.sports.sessions_per_month.max`
- `booking.sports.player_contribution.enabled`

### Required data and transaction safeguards

Proposed logical records: sports_sessions, sports_teams, sports_team_memberships, sports_join_requests, and sports_session_audit_events. These are design names only; no schema is created by this specification.

Joining must be an atomic server-side operation that checks the tenant license, session visibility and status, start-time cutoff, membership eligibility, duplicate membership, team capacity, and any pending request before inserting. Two users competing for the last place must not both be accepted. Captain approval must repeat capacity and eligibility checks inside the same transaction. Team rosters and vacancies must be computed from authoritative records, not browser-provided counts.

### Acceptance scenarios

1. A 5v5 session shows two teams, each with its own player count and remaining places.
2. A 7v7 session with 5 players in one team shows exactly 2 vacant places in that team.
3. A customer can filter by area, date and duration and see only matching public sessions.
4. Instant-join sessions confirm a place only if capacity remains at commit time.
5. Approval-based sessions create a pending request; the place is not counted as occupied until approved (unless a separately configured temporary hold is implemented).
6. When the last place is taken, every other join attempt is rejected safely and the public card refreshes its vacancy count.
7. Private sessions are not discoverable to non-invited users.
8. No customer sees another player's phone number or private details.
9. Multi-hour sessions display correct start/end times and pricing.
10. All join, approve, reject, cancel and roster changes are tenant-scoped and auditable.

### Demo status

A static browser preview is available at `sports-team-open-play-preview.html`. It uses fictional sample sessions and client-side-only interactions. It does not create bookings, reserve real places, process payments, or write to Supabase. Production functionality requires a separately approved database design, server-side transactional RPCs, RLS review, and automated concurrency/security tests.


## Sports venue company dashboard preview

A separate static preview is available at `sports-company-dashboard-preview.html`. It demonstrates:
- Company overview with today's bookings, open sessions, pending join requests, and vacant player places.
- Booking creation by branch, pitch, date, start time, duration, number of teams, players per team, price, visibility, and join policy.
- A sample same-pitch overlap warning before creating a session.
- Booking list with open/closed states, team rosters, vacancy counts, and registration controls.
- Join-request review with approve/reject actions and a capacity re-check before approval.
- Pitch/resource overview and sports-specific operating rules.

The preview is client-side only and uses fictional sample data. Its overlap check and capacity check are illustrative only; production must enforce both transactionally on the server. It does not persist changes, send notifications, or connect to Supabase. The product studio links to both the customer open-team preview and this company dashboard preview.


## Sports leagues and tournament management

The sports booking template includes an optional licensed module, `booking.sports.leagues.enabled`, for each sports-facility tenant. It is managed by the facility/company and remains isolated from other tenants and from Maaref internal operations.

### League setup and schedule model

A league/tournament record should configure:
- Tenant, branch, one or more eligible pitches/resources, organizer and public/private visibility.
- Name, description, logo, competition type, registration opening/closing dates, competition start/end dates, team limit, roster size, substitute limit, eligibility rules and entry fee/payment status.
- Competition format: single round-robin, home/away round-robin, groups then knockout, or knockout. Format is selected explicitly; the system must not assume one format.
- Match duration, halftime/break rules if relevant, preparation/buffer time between matches, points rules, tie-breakers, walkover/default rules, postponement policy and result approval roles.
- Multiple schedule windows: each weekday may have its own local start/end time; the tenant may add multiple windows for the same day. Windows are recurring availability constraints within the league's overall start/end date range, not fixed match appointments.

A league's date range and its playing windows are distinct:
1. Registration window: when teams can apply.
2. Competition date range: earliest and latest dates on which matches may be played.
3. Weekly playing windows: for example Saturday 18:00-23:00, Tuesday 19:00-00:00, Thursday 17:00-22:00 in the branch timezone.
4. Match slot rules: match duration plus changeover/buffer. The scheduler generates candidate slots only inside the weekly windows and competition date range.

### Scheduling and resource conflict rules

- Generate fixtures only after the team roster/registration threshold and competition format are confirmed by the organizer.
- For a single round-robin with N teams, fixtures = N × (N - 1) / 2; for home/away, double that. Ten teams therefore produce 45 matches in a single round-robin or 90 in home/away.
- A ten-team league with six players per team is ten registered squads with up to six active roster places per team (plus any configured substitutes); team count and player count are separate settings.
- Allocate each fixture to an eligible pitch and a candidate slot. Never schedule the same pitch for overlapping intervals. Also enforce team-level conflicts: a team cannot play two matches at once or beyond configured rest limits.
- Respect existing ordinary bookings, maintenance blocks, venue closures, tournament reservations and any pitch-specific operating hours. A league may reserve recurring capacity windows, but the company must decide whether those windows are blocked from public hourly booking or only consumed as each fixture is confirmed.
- If available slots are insufficient for the requested date range, show the shortage and propose extending the range, adding days/hours, adding another pitch, or reducing/altering the format. Never silently overbook.
- Allow manual rescheduling with a reason, notification to affected teams, audit history and a fresh conflict check.
- Support postponement, cancellation, walkover, score entry, score approval, standings recalculation and dispute handling.
- League fixtures are linked to the league and pitch reservation records; they are not ordinary customer bookings that can be independently deleted without league rescheduling rules.

### Company and customer experiences

Company dashboard:
- Create and configure league; choose pitches and date ranges.
- Define weekly day/time windows independently for each day.
- Review team applications, approve/reject, validate roster size and entry-fee status.
- Generate a draft fixture list, inspect capacity/conflicts, then publish it.
- Manage results, standings, postponements, discipline, announcements and reports.

Customer/team portal:
- Discover public leagues and read rules, dates, schedule windows, team limit, roster size, fees and remaining team places.
- Register an existing team or apply to create/join a team if the organizer enables it.
- Submit team roster and captain/contact person; only authorized roles can view private contact details.
- Track application status, fixture calendar, venue, kickoff time, results, standings, notices and postponements.

### Team registration and individual player applications

The customer portal must support both entry paths at the same time:

1. **Full squad registration:** a team captain submits the team name, roster, substitutes (if allowed), and captain details. The company reviews the squad application and can approve, reject, or request corrections.
2. **Individual player application:** any eligible customer can open a public league and submit a player application without already belonging to a team. The application captures the player profile fields configured by the organizer (for example preferred position and a short sports bio) plus private contact details. It is not a team registration and does not consume a roster place while pending.

Individual-player workflow:
- The organizer may review the player pool and assign an approved player to a team with an available roster place, or keep the player in a waitlist.
- Optionally, a team captain may publish a recruitment request for a specific position and review eligible individual applications. The organizer controls whether captains can see or act on these applications.
- A player must explicitly accept a proposed team placement before becoming an active roster member. A pending application or invitation does not reserve a permanent place unless the organizer enables a time-limited hold.
- Prevent duplicate active membership in more than one team in the same league. A player may withdraw a pending application; withdrawal and reassignment are audited.
- When a team is full, it cannot receive another active member. Waitlisted players can be offered a vacancy in order, subject to eligibility and player confirmation.
- League settings define whether individual applications are open, the application cutoff, required profile fields, who can review them, and whether placement is organizer-only or captain-assisted.
- Public discovery shows league rules and remaining squad capacity, but never exposes private phone numbers or player contact details.

The two paths remain distinct: a captain owns a squad application; an individual player owns a player application. The system must not silently convert a group of unrelated individual applicants into a team. If the organizer wants to form teams from individuals, that must be an explicit league option with a separate team-formation/consent step.

### Suggested entitlements

- `booking.sports.leagues.enabled`
- `booking.sports.leagues.max_active.max`
- `booking.sports.leagues.teams_per_league.max`
- `booking.sports.leagues.players_per_team.max`
- `booking.sports.leagues.pitches_per_league.max`
- `booking.sports.leagues.fixtures_per_month.max`
- `booking.sports.leagues.custom_schedule.enabled`
- `booking.sports.leagues.groups.enabled`
- `booking.sports.leagues.knockout.enabled`
- `booking.sports.leagues.public_registration.enabled`
- `booking.sports.leagues.individual_player_applications.enabled`
- `booking.sports.leagues.captain_recruitment.enabled`
- `booking.sports.leagues.player_waitlist.enabled`
- `booking.sports.leagues.results_and_standings.enabled`

### Critical implementation safeguards

Use tenant-scoped league, team, roster, fixture, slot, result, and audit records. Fixture publication and rescheduling must use server-side transactions and resource/team conflict constraints. A browser-side availability preview is advisory only. Store branch timezone and explicit local schedule windows; handle overnight windows (for example 18:00-00:00) as crossing midnight. Do not expose team members' phone numbers publicly. No payment gateway is assumed; fee collection may be recorded manually until a separately approved payment integration exists.

### Demo status

- `sports-customer-hub-preview.html`: customer preview for hourly pitch booking, open-team joining and league discovery/team registration.
- `sports-league-management-preview.html`: company preview for league setup, registration window, competition range, per-weekday playing windows, team limits, match duration, fixtures, results and standings.
- Both are static previews with fictional data and client-side interactions only. They do not persist records, reserve pitches, generate authoritative fixtures, process fees, or write to Supabase.


## Sports team captain recruitment preview

A separate static preview, `sports-team-captain-preview.html`, demonstrates the team-captain workflow:
- Publish or pause a team recruitment notice with desired positions, player count, deadline and notes.
- Review individual player applications and filter by position.
- Recommend a candidate to the league organizer or decline the request.
- View current roster size and prevent recommendations beyond the configured team capacity.
- Keep captain recommendation distinct from final league approval and player acceptance.

This preview uses fictional browser-only data. A recommendation does not create an active membership or reserve a roster place. Production must re-check team capacity, player eligibility and duplicate league membership transactionally on the server, then obtain organizer approval and player acceptance. Private contact details remain hidden unless explicitly authorized.

## Connected sports league workflow preview

The three sports preview pages now share one browser-local demonstration store (sports-league-demo-store.js) when opened from the same origin:
1. A player submits an individual league application from sports-customer-hub-preview.html.
2. The application appears in the captain workspace (sports-team-captain-preview.html), where the captain can recommend or decline it.
3. A captain recommendation appears in the organizer's player-application queue (sports-league-management-preview.html). The organizer can approve it, waitlist it, or reject it.
4. Organizer approval changes the application to awaiting_player; it does not add the player to the roster.
5. The player returns to the customer portal's طلباتي section and explicitly accepts the invitation.
6. Only after acceptance does the shared demo roster gain the player and update the captain's roster count.

The preview uses same-origin browser localStorage and a browser event to refresh the other open pages. It is not cross-device, does not authenticate users, and is not authoritative. Contact data is stored only in the local demo object and is not rendered in the captain or organizer tables. The player lookup is a demonstration convenience, not identity verification.

Production must replace this browser store with authenticated, tenant-scoped server records and transactional operations. The server must re-check league eligibility, duplicate membership and team capacity both when the organizer approves and when the player accepts. No place is counted as occupied before player acceptance unless a separately configured, expiring hold is implemented. All actions must be audited and private contact data must be permission-gated.

**Demo limitation:** this connected workflow remains a static front-end preview. It does not write to Supabase, send notifications, reserve roster places, or update any production schedule. No database migration, deployment, or merge to main is included in this change.