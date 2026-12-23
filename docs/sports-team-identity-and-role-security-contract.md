# Sports Teams — Identity, Membership and Captain Authorization Contract

**Status:** implementation contract / review artifact only. No SQL migration, RPC, tenant, team, membership, or production data is created by this document.

**Purpose:** allow any authenticated Maaref consumer to create a team and become captain of that team only; other authenticated consumers can request or accept membership. Team leadership must never grant facility-owner, branch-manager, organizer, platform-admin, or another team's permissions.

## 1. Product boundary
- One consumer identity and one consumer app. Team creation, team joining, and captain actions are features inside the sports module, not separate account types or APKs.
- A user may create multiple teams. Each team has its own captain and independent membership list.
- Creating Team A grants the creator captain authority for Team A only. It grants no authority over Team B, any venue, booking resource, tenant, branch, league organizer, or platform operation.
- Facility operations and consumer teams are separate authorization domains. A venue owner may manage pitches and booking schedules but is not automatically captain of customer teams.
- This contract covers adult consumer team membership only. Youth/scouting workflows and personal data for minors remain outside this phase.

## 2. Canonical identity and records
Use Supabase Auth auth.uid() as the sole consumer identity. Never accept a caller-supplied user ID as proof of identity.

Proposed logical records (names are conceptual until checked against the live schema and approved):

### sports_teams
- Immutable team UUID; created_by_user_id and captain_user_id referencing authenticated users.
- Display name, sport code, optional description and logo reference.
- Lifecycle status: active, suspended, archived; created/updated timestamps and optimistic version.

### sports_team_members
- Team UUID + user UUID; role captain or member.
- Membership status pending, active, declined, removed, or left.
- Requested/accepted timestamps and actor references.
- Unique team/user pair; no duplicate active membership.

### sports_team_events
- Append-only team-scoped audit events.
- Actor user, event type, target member, safe metadata, timestamp.
- No direct client update/delete.

A separate invitation-token table is optional; if used, store only a hashed, expiring, single-use token. A QR or deep link carries an opaque invitation reference, never a trusted role or user ID.

## 3. Authority rules
| Action | Allowed actor | Server-side rule |
|---|---|---|
| Create team | Any authenticated consumer | Server sets creator and captain to auth.uid() |
| Read active team | Active team member; public fields may be separately exposed | Never expose private contact data by default |
| Request to join | Authenticated non-member | Server derives requester from auth.uid() |
| Accept/decline request | That team's captain | Verify captain equals auth.uid() for the target team |
| Invite member | That team's captain | Team scope resolved server-side; invitee cannot self-assign captain |
| Remove member | That team's captain; self-leave by member | Captain cannot be removed through ordinary member action |
| Transfer captain | Current captain only | Atomic transfer; audit old/new captain; target must be active member |
| Edit team profile | That team's captain | No cross-team ID substitution |
| Archive team | That team's captain, subject to policy | Preserve audit/history; no destructive cascade |

No client field such as role, captain_user_id, created_by_user_id, tenant_id, or organization_id may be trusted on create/join/update commands. The server computes authority from the authenticated session and persisted records.

## 4. Trusted command surface
Final RPC names and signatures must be chosen only after live schema inspection. Required behaviors:
1. create_team: authenticated only; validates normalized name/sport; creates team and captain membership in one transaction; returns the new team.
2. request_team_membership: authenticated only; rejects existing active/pending membership and suspended/archived teams; idempotent request key.
3. decide_team_membership: current captain of that exact team only; accepts/declines a pending request; capacity enforced transactionally if a capacity rule is introduced.
4. leave_team: active member only; cannot strand a team without a captain; requires captain transfer or explicit team archive first.
5. remove_team_member: captain of that exact team only; append audit event.
6. transfer_team_captain: current captain only; target must be an active member; atomically changes captain role and team captain pointer.
7. update_team_profile: current captain only; allowlisted fields only.
8. get_my_teams: derives user from auth.uid() and returns only the caller's memberships and scoped permissions.

Every privileged function must have a fixed safe search_path, explicit EXECUTE grants, and an authorization check in its body. Revoke default PUBLIC/anon execution. Direct table writes from browser clients are not part of the design. RLS and grants must be reviewed table-by-table; enabling RLS alone is not sufficient.

## 5. Integrity and concurrency
- Unique (team_id, user_id) membership.
- One captain per team, with a deferred/transaction-safe consistency rule between sports_teams.captain_user_id and the captain membership row.
- A team must not have two active captain memberships.
- Join requests and captain decisions must lock the relevant team row before checking capacity or state.
- Repeated requests/acceptance must be idempotent; a retry returns the prior outcome rather than adding duplicate membership/events.
- Captain transfer must be atomic: no intermediate state with zero or two captains.
- Team IDs are identifiers, never authorization tokens.
- All team reads and writes must be tenant-neutral consumer scope unless a future reviewed feature explicitly links a team to a commercial tenant. Do not infer tenant authority from a team.

## 6. Mandatory authorization test matrix
Use synthetic users A, B, C and teams Alpha, Beta in isolated staging.

| Scenario | Expected result |
|---|---|
| A creates Alpha | A is captain of Alpha |
| A creates Beta | A is captain of Beta; permissions remain independent |
| B requests Alpha | Pending request attributed to B, regardless of supplied user ID |
| Alpha captain A accepts B | B becomes member of Alpha, not captain |
| B calls captain action for Alpha | Denied |
| A uses Alpha captain action against Beta after B becomes Beta captain | Denied |
| C substitutes another team ID in update/remove/transfer | Denied unless C is that team's captain |
| Caller submits captain_user_id = C during create | Ignored/rejected; creator remains captain |
| Caller submits another user's ID on join | Ignored/rejected; auth.uid() remains requester |
| Duplicate join requests | One membership/request only |
| Captain removes self or leaves without transfer | Denied with stable reason |
| Captain transfers to active member | Exactly one new captain; audit records both actors |
| Suspended/archived team join | Denied |
| Revoked/removed member calls team action | Denied on next request |
| Anonymous caller invokes any private RPC | Denied |
| Cross-team read/write using guessed UUID | Denied |
| Concurrent requests for final team slot | Capacity never exceeded |

Also inspect table grants, RLS, function owners, SECURITY DEFINER usage, safe search paths, and actual anon/authenticated execute privileges in staging.

## 7. Login continuity acceptance
Market and bus pages use the same Supabase project and publishable key on the same origin. Their browser clients must preserve the same default auth storage key and local session behavior.
1. Sign in through market; open bus inside the unified app; bus resolves the same auth.uid() without asking for credentials again.
2. Sign in through bus; open market; market resolves the same user.
3. Sign out from either page; the other page observes session removal and returns to signed-out UI.
4. Refresh each route and reopen the PWA; session remains valid unless the user explicitly signed out or the refresh token is invalid.
5. Verify a second device/session is not unexpectedly signed out by a local logout.
6. Verify no auth token is placed in URL, logs, app query parameters, or notification payloads.

The bus sign-out handler is aligned to scope: local to match the market page. This is a code-level consistency fix, not proof of cross-frame/browser behavior. Runtime/device acceptance remains outstanding.

## 8. Release gates
- Do not implement team RPCs or migrations until the exact live schema, auth model, extension availability, table grants and staging provisioning path are verified.
- Do not apply proposed facility-booking SQL as a substitute for the team domain. Facility bookings and consumer team membership are separate capabilities.
- Run all tests above against isolated PostgreSQL/Supabase staging with synthetic users; include concurrent and negative authorization tests.
- Keep sports preview labels explicit until these tests pass. No real team registration, team membership, booking, payment, or public sports launch may be claimed before backend and device acceptance.
- Production migration and main remain untouched until separate explicit approval.