# Maaref AI Workforce — Transactional RPC Contract

Status: design contract only. This document is not SQL, not a migration, and is not approval to change the database.

## Activation boundary

Task and meeting mutation actions must remain disabled in the Edge Function until all RPCs below are implemented from an approved schema, reviewed, and tested against an isolated PostgreSQL instance. The hard-coded `transactionalWritesReady = false` gate must not be changed as part of schema drafting.

The existing local migration `20261207120000_expose_platform_owner_check_for_ai_workforce.sql` exposes `public.is_platform_owner()`, but the migration reconciliation report marks it as local and absent from the live migration ledger. Its presence in Git is not proof that it is applied in production.

## Required RPCs

### 1. `create_task_with_audit`

One transaction must:
- Require an authenticated caller and verify `private.is_platform_admin()` (or the approved immutable owner-check wrapper); never trust editable profile metadata or organization membership.
- Validate that the assigned employee exists and is enabled.
- Validate title, description, priority, and due date against the approved schema constraints.
- Create the task and its audit event together.
- Enforce request idempotency so a retry cannot create a second task. The final schema must provide a unique idempotency record/key; do not assume the current draft already has one.
- Return only the created task's approved public fields and whether the request was replayed.

If either the task insert, idempotency record, or audit insert fails, the entire transaction must roll back.

### 2. `transition_task_with_audit`

One transaction must:
- Apply the same immutable platform-owner authorization.
- Lock or conditionally update the target task using its expected current status (compare-and-set); stale concurrent requests must not overwrite newer state.
- Enforce the documented transition graph. Completion is allowed only after explicit owner confirmation and must set `approved_by = auth.uid()`.
- Validate any transition-specific input and record the actor, previous state, next state, and reason in the audit event.
- Enforce idempotency for retried transition requests.
- Return the final task state and a replay indicator.

The task state change and audit event must commit together or roll back together.

### 3. `create_meeting_with_audit`

One transaction must:
- Require immutable platform-owner authorization.
- Require a non-empty title and at least one participant.
- Verify every participant key exists and is enabled; reject the entire request if any participant is invalid or duplicated.
- Create the meeting, all participant rows, the idempotency record, and the audit event atomically.
- Return the meeting and validated participant keys.

No meeting may be left behind with a partial participant list or missing audit event.

### 4. `transition_meeting_with_audit`

One transaction must:
- Require immutable platform-owner authorization.
- Use expected-state compare-and-set / row locking.
- Permit start only from `scheduled`; set `started_at` once.
- Permit completion only from `in_progress`; set `ended_at` once and validate that it is not earlier than `started_at`.
- Record actor, previous state, next state, and timestamps in the audit event.
- Enforce idempotency for retried requests.

The meeting transition and audit event must commit together or roll back together.

## Database and privilege requirements

- Derive all object names, column types, constraints, foreign keys, and existing indexes from the recovered authoritative migration/schema sources before implementation. The draft file is a design reference only.
- All RPCs must have a fixed, empty or otherwise rigorously controlled `search_path`; fully qualify referenced objects.
- Revoke execution from `PUBLIC` and `anon`; grant only to `authenticated` after authorization checks are inside each function.
- Do not expose service-role credentials or bypass owner-scoped authorization.
- Keep audit records append-only for the workforce mutation paths; clients must not be able to rewrite or delete them.
- Keep provider inference disabled independently of database write readiness. A successful database transaction must never trigger paid AI inference by itself.

## Isolated test matrix before any live activation

Use a disposable PostgreSQL service/container in CI or a local free container; do not create a paid Supabase project or branch and never use the production database for these tests.

Required tests:
1. Platform owner succeeds; anon, normal organization owner, and delegated staff are denied.
2. Invalid/disabled employee assignment is rejected without task or audit residue.
3. Invalid participant or empty participant list is rejected without meeting or participant residue.
4. A forced audit insert failure rolls back the associated task/meeting mutation.
5. Two concurrent transitions from the same expected state produce one winner; the stale request is rejected.
6. Completion requires explicit owner confirmation and records the approving owner.
7. Replaying the same idempotency key returns the original result without duplicate task, meeting, participants, or audit entries.
8. Invalid lifecycle transitions and timestamp ordering are rejected.
9. RLS and direct table privileges deny non-owner access even when callers bypass the UI.
10. Every mutation path writes exactly one corresponding audit event.

The isolated test harness must use schema fixtures derived from approved source files, not a hand-written substitute that silently diverges from production.

## Release gates

- Recover and verify the original workforce schema/migration source and all dependent definitions.
- Reconcile the owner-check migration against the live migration ledger; do not apply it as part of this work.
- Implement the RPCs in a separate reviewed migration only after the authoritative schema is known.
- Run the isolated PostgreSQL test matrix and the browser/safety suites.
- Review the Edge Function diff and keep the hard gate closed until all checks pass.
- Obtain separate explicit approval before any production migration, Edge Function deployment, enabling `MAAREF_AI_ENABLED`, provider key setup, paid usage, or merge/deployment to the production branch.


## Findings from the QA schema source audit

See `docs/database/MAAREF_AI_WORKFORCE_SCHEMA_GAP_AUDIT.md` for the branch-by-branch source comparison and confirmed gaps. In particular:
- The older `feature/maaref-ai-workforce` draft uses `memberships.member_role = 'owner'`; do not use it. The QA draft uses `private.is_platform_admin()`, but it remains a draft.
- The QA draft has no idempotency ledger/key.
- Authenticated direct UPDATE/DELETE grants on tasks/meetings permit writes that bypass audit-coupled RPCs; remove those mutation grants before activation.
- Make audit immutability explicit with revoked UPDATE/DELETE/TRUNCATE privileges and tests.
- Recover and verify the canonical `private.is_platform_admin()` definition and wrapper migration lineage before writing a disposable fixture.
- Persistent chat/message writes also need partial-failure and idempotency design; the task/meeting RPCs alone do not make chat atomic.

A disposable PostgreSQL service is feasible in CI, but no workforce DB test should be presented as authoritative until its fixture is based on the recovered canonical helper/schema and the gaps above are addressed.


## Canonical owner authorization verified

The authoritative default-branch migration `20261127173046_subscription_policy_and_private_rls_helpers.sql` defines `private.is_platform_admin()` as a SECURITY DEFINER SQL helper with an empty `search_path`, checking `public.platform_admins.user_id = auth.uid()`. It revokes PUBLIC execution and grants the helper to authenticated users only. Delegated staff are handled separately by `private.has_platform_permission(text)`; do not use that broader helper for owner-only workforce actions. See `docs/database/MAAREF_AI_WORKFORCE_SCHEMA_GAP_AUDIT.md` for source and ACL evidence and the remaining production-ledger limitation.


## Owner table constraints for authorization tests

The ordered main replay fixture defines `public.platform_admins(user_id uuid primary key references auth.users(id) on delete cascade, granted_at timestamptz not null default now(), note text)`, enables RLS, and documents no client-side policies plus manual SQL-editor bootstrap. The primary key is per user, not a singleton-owner constraint; the FK cascades on auth-user deletion; no immutable-owner trigger is defined in this fixture. A one-time claim RPC appears in a later replay fixture and is subsequently disabled by migration `20261129040000_lock_used_platform_owner_bootstrap.sql`. Do not re-enable it. Workforce authorization tests must distinguish the platform owner from organization owners and delegated staff. Any stronger singleton/immutability guarantee requires an approved design and separate review; do not silently add it as part of this workforce change.


## Production authorization drift — do not use the older helper verbatim

Read-only production inspection on 2026-12-28 found the live `private.is_platform_admin()` is SECURITY DEFINER/STABLE with an empty `search_path`, denies EXECUTE to `anon`, permits `authenticated`, and denies `service_role`. Its body includes an additional JWT identity allowlist predicate before checking `public.platform_admins`; the default-branch migration definition contains only the table-membership check. The live ledger includes `20261212152517_revoke_direct_access_to_platform_admins`, but its SQL file was not present in the inspected main-branch tree. The production table has RLS enabled, no policies or user-defined triggers, and table privileges only for postgres/service_role. It currently has two owner rows (identities intentionally omitted). The disposable PostgreSQL fixture must not copy the older helper as though it exactly represents production; recover the missing applied SQL source first. See the schema gap audit for full reconciliation.
