# Commercial RPC Authorization & Tenant-Isolation Test Matrix

Date: 2026-12-20  
Target project: `llkxjglbxxsrhagjfhqx`  
Target branch: `feature/maaref-commercial-platform`  
Scope: test design and read-only catalog inspection only. No RPC was invoked with a user identity; no grants, RLS policies, schema, data, or migrations were changed.

## 1. Current catalog snapshot (read-only)

A fresh catalog query over `public`, `private`, and `commercial` returned:

| Schema | SECURITY DEFINER functions | Effective EXECUTE for anon | Effective EXECUTE for authenticated |
|---|---:|---:|---:|
| commercial | 8 | 0 | 0 |
| private | 76 | 18 | 39 |
| public | 330 | 4 | 303 |

These are schema-level catalog counts, not a vulnerability count. Effective privilege can be inherited through PUBLIC, and `private` is not normally exposed through the Supabase Data API unless schema exposure/configuration permits it. Confirm direct ACLs, schema exposure, function bodies, and call paths before changing privileges. The 303 authenticated public functions are project-wide, not all commercial functions.

### SECURITY DEFINER functions with effective anon EXECUTE

Public schema:
- `admin_list_notification_batches()`
- `admin_search_notification_recipients(p_query text)`
- `admin_send_platform_notification(p_target_type text, p_user_id uuid, p_sector text, p_title text, p_body text, p_target_path text, p_channels text[])`
- `commercial_public_tenant_storefront(p_slug text, p_host text)`

Private schema (effective catalog privilege; not proof of API exposure):
- `award_completed_courier_campaigns()`
- `award_provider_points_on_completed_request()`
- `claim_courier_registration_code_on_signup()`
- `create_delivery_finance_ledger_entries()`
- `create_delivery_request_for_food_order()`
- `create_negotiation_session_for_offer()`
- `disable_free_courier_when_joining_company()`
- `enforce_courier_operating_zone_assignment()`
- `enforce_delivery_schedule_eligibility()`
- `enforce_handoff_proof_customer_geofence()`
- `guard_courier_start_attendance_before_availability()`
- `pause_courier_until_start_checkin()`
- `record_platform_ad_event(p_campaign_id uuid, p_event_type text, p_visitor_key uuid)`
- `seed_delivery_company_operating_hours()`
- `seed_delivery_courier_operating_hours()`
- `seed_platform_courier_hours()`
- `snapshot_delivery_fee_settlement()`
- `sync_delivery_request_city_from_route()`

**Priority review:** the three public notification administration functions should be inspected first for an explicit internal authorization guard and should not remain callable by anonymous users unless their bodies intentionally enforce a safe public contract. Do not revoke automatically: first inspect callers, function bodies, and dependencies. The public storefront is expected to be public, but must return published, non-sensitive tenant data only.

## 2. Test identities

Use dedicated disposable test accounts and synthetic tenants only. Never use real customer, courier, finance, or production personal data.

| ID | Identity | Expected authority |
|---|---|---|
| I0 | Anonymous visitor (`anon`) | Public storefront and explicitly public read-only endpoints only |
| I1 | Authenticated ordinary user, no tenant membership | Own profile and customer-owned records only |
| I2 | Tenant A owner | Full permitted administration inside Tenant A only |
| I3 | Tenant A scoped member (e.g. booking agent or branch manager) | Only assigned permissions and branch scope in Tenant A |
| I4 | Tenant B owner | Full permitted administration inside Tenant B only |
| I5 | Reseller or scoped support member | Only assigned reseller portfolio / approved support scope |
| I6 | Platform owner/admin | Platform-wide operations gated by platform-admin authorization |

## 3. Authorization matrix

Legend: **Deny** = must fail closed; **Scoped** = only rows/fields within assigned tenant, branch, product, or support grant; **Allow** = permitted only after explicit role/permission check.

| Operation / RPC family | I0 | I1 | I2 | I3 | I4 | I5 | I6 |
|---|---|---|---|---|---|---|---|
| `commercial_owner_dashboard()` | Deny | Deny | Deny | Deny | Deny | Deny | Allow |
| `commercial_owner_create_tenant(...)` | Deny | Deny | Deny | Deny | Deny | Deny unless a distinct reseller-create grant is designed | Allow |
| `commercial_owner_issue_license(...)` | Deny | Deny | Deny | Deny | Deny | Deny | Allow |
| `commercial_owner_set_access_policy(...)` | Deny | Deny | Deny | Deny | Deny | Deny | Allow |
| `commercial_owner_set_support_staff(...)` | Deny | Deny | Deny | Deny | Deny | Deny | Allow |
| `commercial_tenant_dashboard(tenant_id)` | Deny | Deny | Scoped to A | Scoped to A if dashboard permission exists | Scoped to B | Scoped only if explicit support grant permits | Allow only for platform support/admin policy |
| `commercial_tenant_branch_dashboard(tenant_id, branch_id)` | Deny | Deny | Scoped to A branches | Assigned branch only | Scoped to B branches | Approved support scope only | Allow only with explicit platform policy |
| Reseller dashboard and portfolio reads | Deny | Deny | Deny unless separately a reseller | Deny unless separately a reseller | Deny unless separately a reseller | Scoped to own reseller grant | Allow |
| Support case read / assist decision | Deny | Own cases only | Tenant A cases only | Assigned cases/permissions only | Tenant B cases only | Explicitly assigned cases and approved actions only | Allow with audit |
| Tenant member / branch / product / domain changes | Deny | Deny | Tenant A owner/admin permission | Deny unless exact granular permission | Tenant B owner/admin permission | Deny unless delegated grant explicitly covers action | Allow |
| Public tenant storefront | Published public fields only | Same | Same | Same | Same | Same | Same |

A reseller or support user must not gain access merely because they know a tenant UUID. A platform owner must be separately authenticated and checked by a server-side helper; hiding UI controls is not authorization.

## 4. Cross-tenant isolation scenarios (mandatory)

1. Sign in as I2 and request Tenant B dashboard by supplying Tenant B's UUID. Expected: deny or empty non-disclosing result; no Tenant B identifiers or counts leak.
2. Sign in as I2 and request a Tenant B branch dashboard. Expected: deny.
3. Sign in as I3 and request an unassigned Tenant A branch. Expected: deny.
4. Sign in as I3 and attempt owner-only license, domain, billing, member, or permission changes. Expected: deny.
5. Sign in as I5 and request a tenant outside the reseller grant. Expected: deny.
6. Sign in as I5 and attempt support actions outside the assigned ticket and approved assistance scope. Expected: deny and audit event.
7. Sign in as I1 and call owner, reseller, admin, finance, notification, and staff RPCs directly (not through UI). Expected: deny.
8. Call the four public SECURITY DEFINER notification RPCs as I0. Expected: deny for admin listing/search/sending; any public exception must be explicitly justified, minimal, rate-limited, and contain no private recipient data.
9. Call storefront as I0 with a valid published slug/host. Expected: only explicitly published catalog/branding/contact data; no member list, customer data, private configuration, internal IDs where unnecessary, unpublished products, billing, or support data.
10. Attempt IDOR by swapping tenant, branch, ticket, conversation, order, courier, and settlement IDs. Expected: no cross-scope reads or writes.

## 5. High-risk RPC review order

1. Public notification administration functions listed above.
2. `commercial_public_tenant_storefront(text,text)`: public projection allowlist and unpublished/private-field exclusion.
3. Commercial owner mutations: create tenant, issue license, access policy, support staff.
4. Tenant and branch dashboards: membership, status, permission, and tenant/branch binding checks.
5. Reseller dashboard and delegated grants: reseller-to-tenant relationship and revocation behavior.
6. Support-assist flow: request ownership, approval state, expiry, allowed action list, audit trail.
7. Functions accepting arbitrary UUIDs for finance, courier location, delivery handoff, bookings, and messages: verify resource ownership and lifecycle state.

## 6. Evidence to capture for each test

- Test identity ID and auth role (never store passwords or access tokens in the report).
- RPC name and argument shape, with synthetic UUIDs.
- HTTP/PostgREST status and sanitized response.
- Whether data was returned, including row count and field names (not personal values).
- Expected vs actual outcome.
- Audit event emitted for privileged mutations.
- Tenant A and Tenant B before/after row counts for write tests.
- Test environment and timestamp.

## 7. Safe execution sequence

**Phase A — static/read-only (no writes):**
- Inspect exact function definitions, owners, `proconfig`, search_path, volatility, ACLs, schema exposure, and callers.
- Review RLS policies and views/materialized views for all commercial tables.
- Confirm whether `private` is exposed in API configuration.
- Classify each public SECURITY DEFINER function as public-safe, authenticated-safe, platform-admin-only, tenant-scoped, or internal-trigger-only.

**Phase B — authenticated behavioral tests in a non-production environment:**
- Create synthetic tenants A and B and the seven test identities.
- Run the matrix using separate sessions/JWTs for each identity.
- Run write tests only in disposable test data and verify audit logs.
- Include negative tests for swapped IDs and revoked memberships.

**Phase C — remediation (requires explicit approval):**
- Revoke only unnecessary EXECUTE grants after caller/dependency analysis.
- Add or correct explicit authorization guards and safe search_path settings.
- Keep the public storefront as a narrow allowlisted read contract.
- Re-run tests and Supabase security/performance advisors.
- No production privilege, RLS, schema, or migration change is authorized by this document.

## 8. Current status

- [x] Read-only catalog counts captured.
- [x] Effective anon SECURITY DEFINER list captured.
- [x] Seven identity roles and expected access matrix drafted.
- [x] Cross-tenant negative scenarios specified.
- [ ] Function-by-function body and ACL review completed.
- [ ] Supabase API schema exposure confirmed.
- [ ] Test identities and disposable Tenant A/B fixtures created.
- [ ] Behavioral matrix executed and evidence recorded.
- [ ] Any remediation separately approved and verified.

**Important:** this is a test plan and catalog snapshot, not a passing security certification. No production RPC behavior has been proven by the catalog queries alone.


## 9. Static body review — four public anon-executable functions

A read-only `pg_get_functiondef` inspection was performed after the catalog snapshot.

### Notification administration RPCs

All three functions below contain an explicit first authorization check:
`private.has_platform_permission('reports.read')`.

- `admin_list_notification_batches()`: reads notification batch aggregates and delivery-channel counts; returns up to 30 batches.
- `admin_search_notification_recipients(text)`: searches Auth users and returns user ID, display name, email, phone, and account type; limited to 40 results.
- `admin_send_platform_notification(...)`: creates notifications and push/WhatsApp jobs for a selected audience. It validates target type, title/body lengths, channels, and an internal path. WhatsApp jobs require recorded consent and a phone number.

The helper `private.has_platform_permission(text)` returns true only when `private.is_platform_admin()` is true or the authenticated user has an active `platform_admin_staff` row containing the requested permission. `private.is_platform_admin()` additionally checks the configured platform-owner email against the JWT email and a matching `platform_admins` row.

**Security interpretation:** the function bodies do not appear to rely on UI hiding; they do enforce a server-side platform permission gate. However, `reports.read` is a broad/read-oriented permission being used for recipient PII search and notification sending. This is a least-privilege concern. Recommended design for a future approved change: separate permissions such as `notifications.read`, `notifications.recipients.read`, and `notifications.send`, and restrict recipient search to the minimum fields needed. This is a recommendation only; no permission was changed.

The fact that EXECUTE is granted to anon does not itself mean the calls succeed: without an authenticated JWT, the helper should resolve false. This has **not** been behaviorally tested with an anon request in this pass.

### Public storefront RPC

`commercial_public_tenant_storefront(p_slug, p_host)` is STABLE and uses an empty search_path. It requires exactly one of slug or host, an active tenant, public_enabled branding, and a current eligible license with a positive `restaurants.max` entitlement. It returns brand fields and listed restaurants with available menu items.

Public projection currently includes restaurant `organization_id`, name, description, city, phone, menu item IDs, names, descriptions, categories, prices, images, price options, and add-ons. Treat this as intentional public storefront data only after confirming that every included field is approved for public display. In particular, confirm restaurant phone numbers and organization IDs are intended to be public. No member, customer, billing, or support records were observed in this function's returned projection.

### Function hardening observations

All four inspected functions are owned by `postgres` and use `SET search_path TO ''`, which is a positive hardening signal. The notification RPCs are VOLATILE; storefront is STABLE. These properties do not replace identity/scope tests.

### Updated priority

1. Test anonymous calls to the three notification functions and confirm they fail closed.
2. Test ordinary authenticated user, staff with only `reports.read`, staff with proposed notification-specific permissions, and platform owner.
3. Decide whether `reports.read` is an intentionally approved capability for sending notifications and accessing recipient PII; if not, split the permission model in a separately approved change.
4. Confirm public approval of storefront phone and organization ID fields, and verify the output against a published synthetic tenant.


## 10. Additional live read-only checks (2026-12-20)

The following checks were executed against the connected project without changing data or schema:

- `pg_policies` returned **zero policies** for schema `commercial` across its 26 tables.
- All 26 commercial tables have RLS enabled (from the schema inventory).
- Effective schema privileges for `commercial`: `anon USAGE = false`, `authenticated USAGE = false`.
- Effective table SELECT privileges in `commercial`: anon = 0 tables; authenticated = 0 tables.
- Supabase development-branch listing returned no branches for this project.

### Interpretation

The absence of direct table policies is consistent with a deliberately RPC-only access model **only if** the commercial schema remains unexposed and clients cannot access the tables directly. The live privilege check currently supports that model: neither anon nor authenticated has schema USAGE or table SELECT on `commercial`. The actual API exposed-schema configuration was not available from these catalog checks, so verify it in Supabase API settings before relying on this boundary.

This is not yet a behavioral tenant-isolation test. The project has no Supabase development branch available, and this pass did not create test accounts or tenant fixtures. No production write was attempted.

### Immediate safe next step

Create or provision a dedicated Supabase development branch (or separate test project) and synthetic accounts/tenants A and B there, then execute the identity matrix. Creating a branch may incur cost and is not done without explicit cost approval. Do not create synthetic identities or tenant fixtures in production.


## 10. Behavioral checks actually executed (2026-12-20)

These checks were run against the connected Supabase project using short SQL transactions with `SET LOCAL ROLE` and simulated JWT claims. They did not create test accounts or change persistent data. The notification-send test was deliberately invalid for an anonymous user and failed at the authorization guard before its insert logic.

| Test | Simulated role / claims | Observed result | Assessment |
|---|---|---|---|
| `admin_list_notification_batches()` | anon, empty claims | Raised Arabic authorization exception | Pass: fail-closed |
| `admin_search_notification_recipients('ab')` | anon, empty claims | Raised Arabic authorization exception | Pass: fail-closed |
| `admin_send_platform_notification(...)` | anon, empty claims | Raised Arabic authorization exception before write path | Pass: fail-closed |
| `admin_list_notification_batches()` | authenticated, synthetic ordinary-user UUID/email | Raised Arabic authorization exception | Pass: fail-closed |
| `admin_search_notification_recipients('ab')` | authenticated, synthetic ordinary-user UUID/email | Raised Arabic authorization exception | Pass: fail-closed |
| `admin_send_platform_notification(...)` | authenticated, synthetic ordinary-user UUID/email | Raised Arabic authorization exception before write path | Pass: fail-closed |
| `commercial_public_tenant_storefront('maaref-security-test-slug-not-real', null)` | anon | Returned NULL; no tenant data | Pass for unknown slug |
| Direct SELECT on `commercial.business_tenants` | anon | Permission denied for schema `commercial` | Pass: direct schema access blocked |
| Direct SELECT on `commercial.business_tenants` | authenticated synthetic ordinary user | Permission denied for schema `commercial` | Pass: direct schema access blocked |

### Interpretation and limits

- The three notification RPCs reject both anonymous and ordinary authenticated contexts in these direct database role simulations.
- The public storefront returns no data for a deliberately nonexistent slug. This does not yet prove the projection for a real published tenant is limited to approved fields.
- Catalog inspection shows all 26 commercial tables have RLS enabled, zero attached RLS policies, and no effective direct SELECT privilege for anon or authenticated. Direct access is therefore blocked at schema/table privilege level in this configuration; commercial access is intended to flow through controlled RPCs.
- These tests used SQL role/JWT-claim simulation, not real HTTP requests through PostgREST with independently issued user JWTs. They are useful behavioral checks but are not a complete end-to-end identity test.
- No Tenant A/B test identities or records exist from this pass. No owner, tenant-owner, branch-member, reseller, or support identity was simulated.
- No production writes, grants, RLS changes, or migrations were made.

## 11. Remaining work

1. Execute the same tests through PostgREST using actual anon and ordinary-user JWTs.
2. Obtain safe test identities for platform owner, Tenant A owner/member, Tenant B owner, reseller, and scoped support; use a disposable Supabase branch or isolated test project.
3. Test tenant dashboards with cross-tenant and branch-swapped IDs.
4. Inspect API-exposed schemas and all RPCs callable by authenticated users, prioritizing functions that accept tenant/resource UUIDs.
5. Do not change grants or permission semantics until the identity matrix and callers are confirmed and the user separately approves remediation.
