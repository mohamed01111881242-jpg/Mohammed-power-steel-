# Pilot Tenant — End-to-End Acceptance Plan

**Status:** specification only; no backend, Supabase, Firebase, RLS, RPC, or production data was changed.  
**Target:** one controlled pilot company, then a second isolated company used as the negative-test boundary.  
**Release rule:** no real customer traffic until every security and critical-flow test below passes with recorded evidence.

## 1. Pilot scope

Use one low-risk commercial activity with a real owner account and one staff account. Keep the pilot isolated from Maaref's internal operations. Create a second test tenant solely to prove cross-tenant denial. Do not use real customer, medical, payment, or child data.

The pilot should prove the shared platform foundation, not attempt to activate every vertical at once. After the foundation passes, repeat the same tenant contract for restaurants/food + Mersal delivery, bookings/sports, and the remaining catalog.

## 2. Identity and tenant lifecycle

| ID | Test | Expected result | Evidence |
|---|---|---|---|
| ID-01 | Sign up / sign in as pilot owner | Auth user is authenticated; session survives refresh and expires/revokes correctly | Auth response + browser/device test |
| ID-02 | Create pilot tenant through authorized owner flow | Exactly one tenant is created; creator receives owner membership | Tenant and membership IDs; audit event |
| ID-03 | Invite staff member | Invitation is scoped to the pilot tenant and intended role | Invitation record + accepted membership |
| ID-04 | Revoke staff membership | Staff loses access on next server request, not merely after hiding UI | Before/after API responses |
| ID-05 | Sign in without membership | No private tenant data is returned | Denied API/RPC response |

## 3. Tenant isolation — release blocker

Create Tenant A and Tenant B with separate owner and staff accounts. Run every test through both the UI and direct authenticated API/RPC calls.

- A user from A cannot list, read, update, delete, export, or infer records belonging to B.
- Changing tenant IDs, branch IDs, record IDs, URL parameters, request bodies, or cached client state does not bypass authorization.
- A staff member cannot access branches or resources outside their assigned scope.
- A revoked, suspended, or expired membership is denied server-side.
- Public storefront endpoints return only explicitly public, licensed fields; they never expose member lists, internal notes, private orders, or administrative data.
- Anonymous callers cannot execute administrative or notification-management RPCs.
- Automated tests must assert denial (401/403 or an intentionally non-disclosing empty/not-found response) and verify that no write occurred.

**Pass condition:** zero cross-tenant reads and zero cross-tenant writes across the complete test matrix. Any leak is an immediate stop-ship.

## 4. Roles, permissions, and licensing

- Owner can manage only their own tenant and permitted branches.
- Staff permissions are checked by the backend for each action; UI visibility is not treated as security.
- A staff user cannot grant themselves owner/admin permissions or expand their own scope.
- Disabled or unlicensed features are denied by server APIs, even if a user manually opens the page or calls the endpoint.
- Direct-company and reseller-created tenants retain correct ownership, billing responsibility, and support boundaries.
- Sensitive permission changes require the approved review flow and produce immutable audit evidence.

## 5. One real business workflow

Choose one pilot workflow only after the tenant foundation is secure. For a booking pilot:

1. Owner configures one resource and availability window.
2. Customer creates a booking request.
3. Provider/staff sees only bookings for their tenant and authorized branch.
4. Provider accepts or declines; server validates current state and permission.
5. Customer sees the authoritative status.
6. Duplicate or overlapping booking attempts are rejected atomically.
7. Cancellation and status history are recorded.

For a restaurant/Mersal pilot, keep the food order and delivery task as linked but separate records; validate the parent reference, kitchen status, courier offer/acceptance, pickup, delivery, and cancellation transitions. Do not substitute a local browser simulation for a server-backed test.

## 6. Android and push notification acceptance

- Build each required APK successfully and retain the artifact plus SHA-256.
- Install the pilot APK on a physical Android device.
- Authenticate and resolve tenant membership and role from the backend.
- Register the FCM device token against the authenticated user, tenant, app family, and device; support token refresh and logout/revocation.
- Send a test push from an authorized server path.
- Verify notification receipt in foreground, background, and terminated-app states, including tap/deep-link routing.
- Verify a user cannot receive another tenant's notification.
- Verify logout removes or invalidates the device association.
- Local notifications alone do not satisfy this gate.

## 7. Audit, reliability, and operational checks

- Record actor, tenant, branch, action, target, timestamp, result, and correlation/request ID for sensitive operations.
- Do not log passwords, access tokens, FCM secrets, or unnecessary personal data.
- Verify rate limits, input validation, duplicate request handling, and safe error responses.
- Confirm backups/restore procedure and incident access controls before production use.
- Confirm support staff access is time-bounded, scoped, and auditable.

## 8. Required evidence package

For every test, retain: test ID, environment, test account role (not password), request/response status, expected vs actual result, timestamp, commit/version, and reviewer. Store screenshots only when they do not expose secrets or real personal data.

## 9. Go / no-go checklist

**GO only when all are true:**
- [ ] Owner signup and tenant creation pass.
- [ ] Invitation, role assignment, and revocation pass.
- [ ] Tenant A → Tenant B read/write denial passes for UI and direct API/RPC.
- [ ] RLS policies and RPC grants have been independently reviewed.
- [ ] Licensing and server-side feature entitlements pass.
- [ ] One complete business workflow persists to the backend.
- [ ] APK builds, installs, authenticates, and works on a physical device.
- [ ] FCM background delivery and tenant targeting pass.
- [ ] Audit and recovery checks pass.

A green GitHub Actions build or a published preview is not proof that any of these runtime gates passed.

## 10. Explicitly out of scope until reviewed

This document does not authorize or perform database migrations, schema changes, RLS policy changes, grants/revokes, RPC edits, Firebase project changes, secret creation, production tenant creation, or live notification sends. Prepare proposed SQL and permission changes separately for review and explicit approval before applying them.
