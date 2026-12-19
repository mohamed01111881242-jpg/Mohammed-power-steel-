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
