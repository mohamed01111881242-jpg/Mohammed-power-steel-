# Maaref Digital Menu & Sports Booking — Commercial Launch Plan

**Decision date:** 2026-12-24  
**Code branch:** feature/maaref-commercial-platform  
**Status:** product/launch plan; not a database migration and not an approval to change production.

## Commercial direction

Launch the digital menu first as the first recurring-revenue product. Prepare sports venue booking in parallel, but do not sell sports as live until a real server-side booking lifecycle, tenant isolation, and concurrency gates pass.

Keep one owner-facing workspace per restaurant or venue. Product configuration is dynamic and tenant-owned; no category/resource setup should require a code change.

## Digital menu — launch scope

### P0: required before first paid customer
- One restaurant workspace URL with overview, menu, categories, branches, operating hours, brand, QR/public link, orders and settings as internal sections.
- First-class categories: create, rename, reorder, hide/show, and safe deletion only after moving linked items.
- Menu items: create, edit, duplicate, pause/resume, delete, move category, display order, image upload, description, price, sizes, add-ons, availability.
- Public menu: responsive Arabic-first layout, optional English, restaurant identity, branch selection where configured, empty categories, unavailable-item handling.
- QR per branch/menu, print-ready SVG/PNG/PDF, stable public URL and explicit publish/unpublish controls.
- Roles: owner, manager, menu editor, order/kitchen staff; server-side permission enforcement.
- Order lifecycle: accepted, preparing, ready, handed-off/completed, rejected/cancelled with immutable status history.
- Customer order confirmation and safe retry/idempotency; do not create duplicate parent orders or duplicate delivery handoffs.
- Support and audit: actor, timestamp, action, tenant/branch scope; export menu and order records.
- Public storefront must never expose unpublished items, hidden categories, private notes, staff/customer data or internal IDs beyond what the customer flow needs.

### P1: conversion and retention features
- Search/filter within menu; featured/bestseller labels; availability schedules and sold-out toggles.
- Offers, bundles/meals, meal modifiers, allergen/dietary tags and clear Arabic typography.
- Table QR and table-specific ordering only after payment/order ownership policy is settled.
- Menu import from spreadsheet/PDF/photo as an assisted setup service; owner confirms extracted prices before publishing.
- View analytics: QR scans, unique visits, top viewed items, click-to-call/WhatsApp, order conversion, branch comparison.
- Customer feedback/rating with moderation and anti-spam.
- Downloadable sales/order reports and menu change history.

### P2: upsell modules
- Kitchen display with sound and station routing.
- POS/cashier, shifts, discounts, tax/invoice integrations, inventory and suppliers.
- Loyalty, coupon campaigns, customer segments and scheduled promotions.
- Delivery partner integrations and dispatch visibility; delivery charges and courier ownership stay separate from restaurant menu subscription.
- Custom domain and branded removal of Maaref identity.

## Sports venues — commercial launch scope

### P0: required before selling live bookings
- Venue/branch profile, verified map pin, directions and contact/working hours.
- Multiple resources per venue: 5-a-side, 7-a-side, 11-a-side, padel/other courts as licensed.
- Resource-level weekly hours, special opening windows, holidays, maintenance blocks and temporary closures.
- Calendar day/week/list, availability search, configurable durations and buffer/cleanup time.
- Peak/off-peak pricing, weekend/holiday prices, packages and price snapshots.
- Booking request, confirmation, rejection, reschedule, cancellation and no-show states.
- Deposits/manual payment ledger and receipt references; booking state and payment state must remain separate.
- Reception/manager/owner roles scoped to assigned branches; accountant read-only finance scope.
- Customer booking history, cancellation rules, automated reminders after a reviewed notification channel exists.
- Immutable status history, audit trail, exports and daily cash reconciliation.
- Database-enforced overlap prevention, atomic booking command, idempotency and tenant/branch isolation.
- Public discovery and booking only after server authorization, anti-abuse and privacy reviews.

### P1: demand and retention
- Customer self-service booking and cancellation under policy.
- Repeat weekly bookings for teams and recurring reservations.
- Quiet-hour promotions, discount codes and package credits.
- QR check-in, arrival tracking and attendance/no-show tracking.
- Waitlist for popular time slots and cancellation vacancy notifications.
- Player/team formation ("العب مع فريق") linked to a real facility booking and capacity-safe join requests.
- Reviews after completed bookings; venue response and moderation.
- Venue utilization, peak slots, revenue by resource, cancellation/no-show and customer repeat-rate reports.
- WhatsApp deep-link for inquiries and confirmations; paid/authorized messaging integrations only if required.

### P2: sports community expansion
- Leagues/tournaments, fixtures, standings, results, referees and tournament finance.
- Team captain workspace, player roster and team invitations.
- Open-play discovery, team balancing and player matching.
- Academies/training schedules and subscriptions.
- Scouts and youth pathways only after separate safeguarding, consent, age verification and privacy design. No public discovery of identifiable minors by default.

## Suggested launch pricing — hypotheses to validate with 5–10 Egyptian businesses

Prices below are Maaref proposed introductory prices, not competitor quotes or published tariffs. Core owner controls are included in every paid tier; add-ons are separately purchased modules, not permission upgrades.

### Digital menu
- Starter: EGP 149/month — one branch, QR/public menu, categories/items, basic branding.
- Professional: EGP 299/month — more branches, staff roles, sizes/add-ons, analytics and advanced branding.
- Orders: EGP 499/month — order intake, kitchen workflow, status updates and operational reports.
- Annual billing: charge the equivalent of 10 months for 12 months, only after service stability and support scope are established.
- Optional setup/onboarding fee for importing menu, photography and QR print preparation.

### Sports booking
- One resource/one pitch: EGP 499/month.
- Up to three resources: EGP 999/month.
- Up to six resources: EGP 1,799/month.
- Validate willingness to pay before final price; offer a 14-day controlled trial.
- Do not add per-booking commission during initial launch; fixed subscription is easier to explain and reconcile.
- Annual billing discount after retention is proven.

## Free infrastructure and upgrade policy

Supabase organization currently reports the Free plan. The production database was measured at approximately 171 MB; current menu items table is 48 KB and service_requests contains 11 rows from the preceding 30 days. Storage objects query returned no rows. These are point-in-time measurements and must be rechecked before billing decisions. For planning only, USD/EGP was approximately 53.90 on 2026-12-23; actual bank/card conversion and fees may differ.

Free plan quotas (verify current official pricing before purchase):
- 500 MB database per project.
- 5 GB uncached egress and 5 GB cached egress.
- 1 GB file storage.
- 50,000 monthly active Auth users.
- Free projects can pause after a week of low activity and do not include Pro daily backups.

Internal early-warning thresholds (not vendor hard limits):
- Database at 350–400 MB.
- Egress at 70–80% of monthly quota.
- Storage at 700–800 MB.
- Auth MAU at 40,000.
- Any repeated pause or reliability issue affecting a paying customer.

Move the production project to Pro before accepting the first paid customer who relies on the menu or bookings for daily operations. Supabase Pro is listed from USD 25/month for the first project, approximately EGP 1,348/month at EGP 53.90/USD; actual bank/card conversion and fees may differ. The temporary test branch at USD 0.01344/hour is approximately EGP 0.72/hour or EGP 522 for 30 days continuously. Usage beyond included quotas, larger compute, extra projects and optional add-ons can increase the bill. Keep test branches temporary and obtain explicit cost approval before creating paid branches.

No exact daily request threshold should be advertised: Supabase API requests are not the main Free-plan quota. Egress, storage, database size, Auth MAU, compute and reliability are the practical triggers. Compress images, lazy-load them, cache public menu assets, paginate orders and apply retention to operational logs only after reviewing their purpose.

## Release gates

### Menu paid-launch gate
- Category migration tested on isolated PostgreSQL.
- Owner category/item CRUD verified against real RLS and multiple restaurant accounts.
- Public RPC returns only published/active categories and available items.
- Upload, QR scan from a real phone camera, branch switching and publish/unpublish verified.
- Complete order lifecycle and duplicate-submit protection pass.
- Real Android tests cover login, role scope, notifications and background behavior where relevant.
- Backup, restore and support procedures are documented.

### Sports paid-launch gate
- Dedicated booking product/plan/entitlements are seeded only through approved migration.
- Sports-specific branch/facility provisioning; never reuse restaurant branch RPC.
- Real server-side availability, overlap exclusion/locking, idempotency and pricing validation.
- Cross-tenant/cross-branch negative tests pass.
- Booking lifecycle, cancellation, reschedule, manual collection and audit reconciliation pass.
- Public booking remains disabled until the above gates pass.
- Physical Android tests and real notification routing pass before mobile claims.

## Current blockers observed on 2026-12-24

- commercial.products currently contains digital_menu as in_development; no booking_management product exists in the live catalog.
- Commercial sports product/plan and sports schema exist only as proposed files; no sports tables or product license are live.
- Menu categories are still text values on restaurant_menu_items in production; the independent category migration is proposed only.
- The production Supabase project is on Free and has no isolated development branch.
- The current menu category UI must retain a legacy fallback until the migration is safely applied and tested.
- No production schema, license catalog, tenant or branch changes are authorized by this plan.

## Customer ownership and monetization rules

### Restaurant owner permissions included in the base subscription
The restaurant owner must be able to manage the complete restaurant identity and menu without buying an add-on: restaurant name, logo, colors, description, phone/contact links, branch details, working hours, menu categories, products, prices, photos, descriptions, sizes, modifiers/add-ons, availability, sort order, publish/unpublish, QR links and staff permissions. These are owner controls, not paid add-ons. The restaurant owns its brand and content; Maaref supplies the software, hosting and controls. Export of restaurant-owned menu data should be supported.

### Paid add-ons are capabilities, not basic permissions
Examples: online order intake, kitchen display/sound, advanced analytics, customer loyalty, campaigns/coupons, POS/inventory integration, delivery integrations, custom domain, branded removal, menu import/onboarding service and extra branch quotas. Each add-on requires an explicit request, approved price/term, active entitlement, visible renewal/expiry and a cancel path. Disabling an add-on must not delete restaurant data. No silent enrollment.

### Sports owner permissions included in the base subscription
Venue owner can edit venue identity, logo, photos, contact, location pin, opening hours, pitches/resources, price rules, maintenance closures, booking policies, staff roles, booking calendar and customer communications. Paid add-ons can include leagues/tournaments, player matching, recurring team subscriptions, advanced finance/analytics, promotions, multi-venue management and custom branding.

## Facebook and community distribution

- Meta's Facebook Groups API and group publishing permissions were removed in 2024. Do not promise direct automatic publishing into Groups through the official Graph API.
- Provide campaign kit generation: Arabic post copy, square story/post artwork, trackable public venue URL, and a Share/Copy action. A human account owner posts to the groups where they are a member and follows each group's rules.
- A Facebook Page can be connected for publishing only after Meta login, Page role/task checks, required Page permissions, and App Review/Advanced Access where required. Do not collect Facebook passwords or use undocumented endpoints.
- Track campaign source through signed short links/UTM tags, not group-member scraping.

## Sports QR and direct-install distribution

- Separate QR intents: public venue/profile+booking; a specific match/team join invitation; team-captain invite; and role-specific app download.
- QR payloads contain opaque, revocable, expiring invite tokens or public short links only; never credentials, tenant secrets, raw authorization claims, or permanent admin rights.
- Team join tokens are scoped to one team/match, role and expiry; accepting an invite still requires sign-in, server-side eligibility/capacity checks and captain/organizer approval according to policy.
- App download page resolves the correct role-specific APK from a controlled release manifest. Display package ID, version, release date, SHA-256 checksum, signing identity and install/update instructions. Only distribute signed release APKs; debug builds remain tester-only.
- Provide HTTPS Android App Links with a verified `/.well-known/assetlinks.json` matching the production signing certificate. If the app is not installed, the link falls back to a secure web join/download page. Do not promise silent installation; Android may require the user to approve installing from that source and may show Play Protect warnings.
- Do not make a release link public until the APK build, signature, checksum, malware scan and physical-device installation/update tests pass.

## Commercial release order
1. Restaurant menu base controls and publish/QR are complete and verified; first paid tier can be sold.
2. Restaurant order/kitchen add-on only after end-to-end order, duplicate prevention, notifications and kitchen tests.
3. Sports facility manager pilot with real database-backed bookings, conflict prevention, tenant isolation and payment-state separation.
4. Public team-join QR and role-based APK release only after server-side invitation, signing and device tests.
5. Facebook Page connection after Meta review; Facebook Group promotion remains share-and-post-by-human unless Meta publishes an official replacement.

## Sources consulted
- Supabase pricing: https://supabase.com/pricing
- Supabase billing quotas: https://supabase.com/docs/guides/platform/billing-on-supabase
- Supabase database-only costs and free project pausing: https://supabase.com/kb/faqs/platform/database-only-cost
- Egypt menu competitors: https://menurium.net/pricing/ ; https://www.felmenu.com/pricing ; https://2tlob.com/en/pricing/ ; https://obelixagency.com/egypt/digital-menu/
- Egypt sports booking competitor: https://matchena.com/en/partners


## Unified consumer app and single-QR decision (2026-12-24)

- One public Maaref app, one customer download URL and one general QR. Do not ask customers to choose among separate bus, sports, player or captain APKs.
- Bus is a module inside the main consumer app. Sports is a module inside the same app, accessible from a persistent bottom-navigation entry (working label: «العب مع معارف»; alternative «احجز والعب»).
- A single signed-in user can browse venues, book a pitch, join an existing team, or create a team. The creator becomes captain of that team only; captain permissions are team-scoped and can be transferred/revoked according to policy. No separate captain account type or captain install.
- Deep links and QR codes open the relevant in-app destination (venue, booking, match or team invitation) within the same app. If not installed, HTTPS fallback opens the single app download/landing page and preserves the destination for post-install continuation where supported.
- Role-specific internal apps (Work, Courier, Driver, Admin) may remain separate for operational security; they are not public customer choices. Restaurant and facility owners use the unified Work workspace or a secure web owner portal, not a second customer app.
- Keep sports data and workflows modular behind the same app shell: venue discovery, availability, booking, create/join team, match, team roster, captain tools, booking history, notifications and support. The visual shell and authentication are shared; server-side role/tenant policies remain separate and strict.

## Required product acceptance for the unified app

1. A fresh customer installs via one QR/link, registers once and can enter both bus and sports modules without a second account or APK.
2. The same customer can create a team and join another team; team captain tools appear only for teams they own/manage.
3. A QR invite opened while signed out is preserved through sign-in and resolves to the correct team/match after eligibility and expiry checks.
4. Bottom navigation is consistent across modules; back navigation returns to the main app rather than a separate app landing page.
5. App install and update use a signed production build; no debug APK is linked publicly.
6. Bus and sports backend permissions, booking capacity and tenant boundaries remain enforced server-side; unified UI does not imply shared privileges.
