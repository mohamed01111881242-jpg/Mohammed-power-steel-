# AI Workforce — Transactional RPC Contract (Review Only)

Status: design contract only. This document is not SQL, not a migration, and does not authorize any production database change.

## Current verified boundary

- The current Edge Function performs business-row writes and audit inserts as separate Data API requests. A failure between them can leave a task or meeting changed without its audit record.
- The QA branch blocks all mutating workforce actions with a hard-coded 503 gate until server-side transactional RPCs are implemented and tested.
- The only existing workforce-related migration found in the feature branch is `20261207120000_expose_platform_owner_check_for_ai_workforce.sql`; it exposes the owner-check RPC. It does not create workforce tables.
- `docs/database/MAAREF_AI_WORKFORCE_SCHEMA_DRAFT.sql` remains a design draft, not an approved migration source. Do not apply it as-is.

## Required RPC contracts

All RPCs must execute as one PostgreSQL transaction. They must derive the acting user from `auth.uid()`; callers must not be allowed to choose or spoof the actor ID. They must verify the immutable platform-owner helper inside the transaction and reject non-owners.

### 1. `create_task_with_audit`

Inputs (logical contract):
- enabled employee key
- title, description, priority, optional due date
- client-generated idempotency key

Atomic behavior:
1. Validate required fields, lengths, priority, and enabled employee.
2. Enforce owner authorization.
3. Create exactly one task.
4. Insert the matching `task.created` audit event referencing the created task.
5. Persist idempotency outcome so a retry returns the original result rather than creating a duplicate.

### 2. `transition_task_with_audit`

Inputs:
- task ID
- expected current status
- requested next status
- explicit completion-confirmation flag
- idempotency key

Atomic behavior:
1. Enforce owner authorization and validate the permitted state transition.
2. Update only when the stored status equals the expected status (compare-and-set).
3. When moving to `completed`, require explicit owner confirmation and set `approved_by = auth.uid()` in the same transaction.
4. Insert `task.status_changed` audit data with old/new statuses in the same transaction.
5. On stale status, reject with a conflict and make no audit or state change.
6. A retry with the same idempotency key must not apply the transition twice.

### 3. `create_meeting_with_audit`

Inputs:
- title and agenda
- one or more enabled employee keys
- idempotency key

Atomic behavior:
1. Enforce owner authorization and validate every participant.
2. Create the meeting.
3. Create all participant rows.
4. Insert the `meeting.created` audit event.
5. Commit all rows together or roll back all rows.
6. A retry must return the original meeting, not create a second one.

### 4. `transition_meeting_with_audit`

Inputs:
- meeting ID
- expected current status
- requested next status (`scheduled -> in_progress` or `in_progress -> completed`)
- idempotency key

Atomic behavior:
1. Enforce owner authorization and compare-and-set the expected status.
2. Set `started_at` on start or `ended_at` on completion in the same update.
3. Insert the corresponding `meeting.started` or `meeting.completed` audit event.
4. Reject stale/invalid transitions without changing either state or audit.
5. Make retries idempotent.

## Mandatory verification before removing the code gate

- Confirm the authoritative schema, constraints, foreign keys, indexes, RLS policies, grants, and existing audit event conventions from approved source files and a reconciled migration history.
- Add tests for non-owner rejection, missing/disabled employee, invalid transition, stale expected status, duplicate idempotency key, audit-insert failure rollback, participant failure rollback, and concurrent duplicate requests.
- Run integration tests against a disposable PostgreSQL instance in CI. The instance must be ephemeral and must not use Supabase production, `qafla-production`, or any paid database resource.
- Verify the transaction rollback cases by deliberately causing the audit/participant insert to fail and asserting that no parent row remains.
- Keep AI provider execution disabled until a separate explicit enablement decision, server-side API key setup, and tested spend cap exist.

## Current decision

Keep `transactionalWritesReady = false`. Do not deploy the Edge Function, apply migrations, modify production, enable the AI provider, or merge the workforce PR based only on browser tests.
