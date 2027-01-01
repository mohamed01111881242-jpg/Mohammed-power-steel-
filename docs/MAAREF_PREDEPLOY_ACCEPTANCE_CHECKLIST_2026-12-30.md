# Maaref pre-deployment acceptance checklist — 2026-12-30

This checklist is a release gate, not evidence that a flow has already passed. Mark each item only after a real test account completes it in the intended environment and attach the run ID, screenshot, or sanitized log.

## 1. Release candidate identity
- [ ] Confirm the deployed source commit equals the approved release candidate SHA.
- [ ] Confirm the Pages artifact records the source commits for root, operational preview, and commercial preview.
- [ ] Confirm no unrelated repository/project is included.
- [ ] Confirm no paid service, domain, email plan, or production resource is required unexpectedly.

## 2. Customer journey
- [ ] Sign up, sign in, sign out, and password recovery.
- [ ] Create a request with valid required fields and reject invalid/incomplete input.
- [ ] Customer sees only their own requests, messages, order details, and permitted tracking data.
- [ ] Customer cannot see another tenant's or another customer's private records.
- [ ] Customer receives request, offer, status, and follow-up notifications.
- [ ] Cancel/reopen behavior follows the allowed state transitions and creates an audit trail.

## 3. Provider / organization journey
- [ ] Organization owner and member sign-in; organization membership and role are enforced server-side.
- [ ] Provider sees only requests routed to their organization and service area.
- [ ] Provider accepts/rejects an offer; concurrent acceptance does not create two winners.
- [ ] Provider updates work/order status and customer sees the correct timeline.
- [ ] Provider cannot read or modify another organization's records.
- [ ] Restaurant delivery handoff, pickup location, route quote, partner dispatch, and SLA fallback are verified where enabled.

## 4. Courier journey
- [ ] Courier sees only their own profile, shifts, wallet, assigned tasks, and permitted location data.
- [ ] Organization courier cannot read another organization's schedule or task data.
- [ ] Platform courier cannot read another courier's private data without owner authorization.
- [ ] Legacy platform-staff permissions do not bypass organization scope.
- [ ] Courier accepts/rejects an offer; expired offers and fallback dispatch behave correctly.
- [ ] Pickup and delivery proof enforce required GPS/geofence and customer handoff checks.
- [ ] Shift changes, attendance, leave, and schedule visibility behave correctly.

## 5. Platform admin and delegated staff
- [ ] Platform owner can access the owner control center.
- [ ] Non-owner staff cannot access platform-wide user directory, finance, reports, or global courier shift administration unless explicitly authorized by a verified server-side policy.
- [ ] Staff can be created, activated, deactivated, and assigned only supported permissions.
- [ ] Department-scoped support staff see only overlapping support departments.
- [ ] Platform owner appears once in support roster even if also represented in staff records.
- [ ] Audit log records staff permission, assignment, SLA policy, and sensitive administrative changes.
- [ ] Append-only audit behavior is verified for ordinary authenticated users.

## 6. Support operations
- [ ] Requester sees their own support case and related permitted context.
- [ ] Assigned active agent sees only cases in their current department scope.
- [ ] Inactive former assignee and wrong-department agent are denied immediately.
- [ ] Supervisor and platform owner see the intended full support queue.
- [ ] Internal notes are not exposed to requesters.
- [ ] Assignment/transfer requires an active eligible agent or platform owner.
- [ ] SLA priority, pause, resume, remaining time, escalation, and analytics are correct.
- [ ] Unknown and unauthorized case IDs return the same authorization response.

## 7. Bus / transport
- [ ] Passenger booking, driver offer sequence, accept/reject/expiry, and capacity behavior.
- [ ] Driver and passenger views remain tenant- and identity-scoped.
- [ ] Trip auto-close policy and arrival/drop-off notifications work as configured.
- [ ] Route, stop, fare, and waitlist changes are blocked during protected live-trip states.

## 8. Commercial catalog and tenant workspace
- [ ] Owner can create/review/activate a company or application request.
- [ ] Tenant membership, role, license/subscription, and entitlement limits are enforced.
- [ ] Tenant branding, logo, domain verification, storefront, and catalog are isolated by tenant.
- [ ] Reseller/partner grants and revocations are audited.
- [ ] Tenant support staff cannot access another tenant's cases or customer data.
- [ ] Billing/settlement views are tested without initiating real payments unless separately approved.

## 9. Notifications and realtime
- [ ] In-app notifications are delivered to the intended recipient only.
- [ ] Realtime updates reflect database state without exposing another tenant's events.
- [ ] Push is enabled only for registered devices and valid preferences.
- [ ] Retry, failure, and duplicate-delivery behavior is checked.
- [ ] Background sound/urgent alerts do not loop indefinitely after acknowledgement.

## 10. Database and release safety
- [ ] Full migration replay passes on disposable PostgreSQL/Supabase using this exact commit.
- [ ] Migration versions are unique and ordered; all referenced tables, columns, helpers, and RPCs exist before use.
- [ ] RLS, grants, SECURITY DEFINER search_path, and RPC authorization are reviewed.
- [ ] Production backup/export is completed and its recovery procedure is verified before any migration.
- [ ] Rollback plan identifies reversible app deployment and any forward-fix-only database migration.
- [ ] Production migration list is rechecked immediately before release; do not apply migrations from an unapproved branch.
- [ ] Production smoke test confirms login, customer request, provider response, courier task, admin access, support access, and tenant isolation.
- [ ] Error monitoring, logs, and support contact are ready before opening access to customers.

## Current known release gates
- Production migration history observed through `20261229232140`.
- The production database did not contain the candidate support department helper, SLA policy table, or SLA pause trigger at the time of read-only inspection; the candidate includes their foundational migrations.
- Latest support runtime/static CI passed on run #3074.
- Latest full disposable migration replay after the SLA ordering corrections is pending as run #1192.
- No production migrations, production data, secrets, or deployment workflows have been changed or run.


## 4A. Courier application documents and platform approval — mandatory gate for every courier
- [ ] Both independent Maaref couriers and delivery-company couriers upload the required document images from the actual courier portal.
- [ ] Uploads are stored in a private storage bucket; no public object URLs or browser-embedded service-role credentials are used.
- [ ] Allowed image MIME types and maximum file size are enforced by storage configuration and server-side policy, not only by HTML validation.
- [ ] Object paths are bound to the authenticated courier and the exact pending application; another courier cannot upload, list, replace, or read the files.
- [ ] The applicant can read only their own submitted documents; the authorized Maaref reviewer can inspect them using short-lived signed URLs.
- [ ] Document metadata records the applicant, application type, document type, storage path, upload time, and review state.
- [ ] Company acceptance alone does not activate a courier or create an operational membership; final activation requires Maaref platform approval.
- [ ] Independent and company couriers remain unavailable and cannot receive, list, accept, or execute new tasks until platform approval is recorded server-side.
- [ ] Rejection, suspension, or withdrawal disables new task assignment and availability; active-task handling is explicitly tested.
- [ ] Approval/rejection records reviewer identity, timestamp, reason, and an immutable audit event.
- [ ] Tests cover forged storage paths, wrong-user reads, wrong-tenant reads, oversized/unsupported files, pending/rejected accounts, and attempts to call task RPCs directly before approval.

**Current implementation audit (2026-12-30, release candidate only):** The draft PR now includes:
- Private application-document storage, per-user object paths, owner-only upload/read, authorized reviewer access through short-lived signed URLs, and document metadata.
- Individual document review status, reviewer identity/time/reason, an append-only review-event table, and admin actions to approve/reject each document.
- Courier approval requires the identity-front, driving-licence, and vehicle-registration documents to be explicitly approved by a platform reviewer before account activation.
- Both independent and delivery-company courier portals display their document review status.
- Delivery-company couriers require both an active company-side profile and Maaref platform approval. The database checks the exact delivery-company membership on presence and assignment changes.
- Independent couriers now also have database-level availability and assignment gates; client-side hiding is not the only protection. Both company and independent task-list RPCs hide unapproved new offers, and the independent route RPC refuses routes for unaccepted offers.
- Rejecting a required document revokes new-task eligibility and turns off availability. Already accepted/in-progress deliveries can still complete; pending or suspended couriers cannot see new offers, accept new offers, or receive new assignments.
- Existing previously approved independent couriers and previously online company couriers are returned to pending/offline for the new review. This is a deliberate release-time operational change and has **not** been applied to production.

**Latest verification:** JavaScript syntax and the courier static safeguards passed on the earlier candidate validation run after the test-regex correction; the latest task-visibility migration has since been added and is awaiting a fresh CI run. The full disposable migration replay for the latest migrations is queued/pending. Do not treat queued or in-progress jobs as passed.

**Remaining unverified release blockers:** real independent and company test accounts have not yet completed end-to-end upload/review/approval/task journeys; wrong-user and wrong-company storage access still need runtime negative tests; direct task-RPC bypass and suspension behavior need runtime acceptance tests; application withdrawal and document replacement/resubmission UX remain to be completed. Do not mark this section complete or enable production dispatch until these tests pass and the re-review pause is operationally planned.


## Commercial owner workspace — candidate update (2026-12-30)
The release candidate now links the main owner dashboard to the separate commercial administration workspace. That workspace reads the owner-only commercial directory and renders direct companies, reseller companies, and nested license details. It also exposes direct-company creation in pending status, company activation/suspension/closure, license issuance, and license status/date changes. A server-side migration prevents trial/active licenses from being issued before the tenant is active.

**Status: WIRED-UNVERIFIED, not LIVE-VERIFIED.** No authorized owner JWT end-to-end test has yet been completed for direct company creation, reseller company visibility, tenant status transitions, license issuance, license updates, invoices, collection review, or tenant isolation. Production database and commercial data have not been changed.


## Hard blocker — commercial migration source history
Production migration inventory reports 33 commercial and commercial-support migrations, but the release branch has no matching commercial foundation SQL files. A disposable full replay confirmed the `commercial` schema is absent when the new owner lifecycle function is reached. The speculative migrations added during this session were removed, and the replay count was reduced to match the retained migration files. Recover the exact 33 original migration sources and restore them in dependency order before merge or deployment. Do not recreate this schema by guessing from production metadata. Commercial owner UI remains wired but backend lifecycle is not replay-verified. Production remains unchanged.
