# Marsool authorization source-trace findings — 2026-12-29

Branch: `feat/automatic-egypt-city-boundaries-2026-12-28`
Reviewed head before this report: `b0c2eb5a316d54c44991b0612e35c95dc4f03c9d`

## Findings added after the integration review

### 1. Owner identity source is not yet fully proven by the canonical migration chain
The tracked bootstrap fixture
`supabase/tests/fixtures/main-replay-bootstrap/20261128012926_secure_first_owner_claim.sql`
contains a one-time claim RPC that inserts into `public.platform_admins`.
The reviewed initial schema fixture and the reviewed canonical migration files
do not define that table. The exact canonical DDL, constraints, indexes,
RLS, and grants for `public.platform_admins` therefore remain unverified.
Do not create Marsool privileged RPCs on the assumption that an unseen table
definition has any particular constraints.

### 2. Staff permission helper source is incomplete
The staff bootstrap fixture
`20261206020321_expand_scoped_platform_staff_permissions.sql`
defines `public.admin_check_platform_permission(text)` and calls
`private.has_platform_permission(text)` after the later migration changes
the public probe to SECURITY INVOKER. The reviewed source set does not yet
show the complete private helper definition and its exact ACL. This is a
hard stop for designing permission-based Marsool staff access. Marsool
administrative RPCs should use the already verified platform-owner gate
until the full staff permission implementation is sourced and tested.

### 3. Platform audit log access pattern
`20261203010000_admin_organization_moderation_and_audit.sql`:
- enables RLS;
- revokes all direct privileges from anon and authenticated;
- grants authenticated SELECT only;
- limits SELECT through `private.is_platform_admin()`;
- writes audit rows inside a SECURITY DEFINER admin RPC.

The feature-control fixture also contains a private trigger function that
appends audit rows on feature-control insert/update/delete. This confirms
the intended server-side append pattern. It does not, by itself, prove
database-owner/service-role immutability of the audit table. For Marsool,
keep client direct writes revoked, append audit rows inside trusted RPCs,
and add tests that ordinary users cannot insert/update/delete. Do not claim
tamper-proof immutability against privileged database operators.

### 4. Existing organization and membership invariants
The original schema constrains organization account types and membership
roles. Later migrations add `restaurant` and `delivery_company`; the
reviewed contract design must not add a Marsool account type. General
membership remains an identity/organization relation, not a Marsool
operating entitlement. Marsool company courier membership must be separately
granted against an approved/active Marsool contract.

## Required source closure before DDL
1. Recover the exact canonical DDL and ACL for `public.platform_admins`
   and `public.platform_admin_staff` from the authoritative source that
   produced the replayed database. Do not invent replacement definitions.
2. Recover the complete definition, grants, and revokes for
   `private.has_platform_permission(text)`.
3. Compare those source definitions with the disposable replay's actual
   catalog (constraints, policies, grants, function security/search_path).
4. Specify and test Marsool owner/admin/staff permissions, contract lifecycle,
   company membership, courier groups/shifts/supervisor scope, request RLS,
   and ledger isolation before writing the first migration.
5. Add negative tests for client writes to the platform audit log and
   cross-company/cross-contract data access.

## Current execution boundary
No production writes, no migration run against production, no main merge,
and no deployment. No Marsool migration has been created. The latest branch
head has no push replay run associated with it; the earlier successful
disposable replay remains tied to its earlier commit only.
