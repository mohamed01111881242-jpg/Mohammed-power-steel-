# Courier trigger privilege and isolated replay next-five-step checkpoint — 2026-12-21

## Scope and safety
This checkpoint records the next five planned actions for the Maaref commercial backend. All production database work in this pass was read-only catalog inspection. No production schema, data, grants, policies, functions, or triggers were changed. No paid Supabase branch was created, no workflow was manually dispatched or rerun, and no changes were made to main.

## Step 1 — Function owners and trigger attachments
A read-only catalog query inspected the three private trigger functions previously found with NULL per-function ACLs.

All three are owned by postgres:
- private.seed_platform_courier_hours()
- private.guard_courier_start_attendance_before_availability()
- private.enforce_courier_operating_zone_assignment()

Five enabled, non-internal triggers were confirmed:
- seed_platform_courier_hours_after_insert on public.platform_courier_profiles AFTER INSERT
- trg_guard_delivery_start_attendance on public.delivery_courier_presence BEFORE INSERT OR UPDATE OF is_available
- trg_guard_platform_start_attendance on public.platform_courier_presence BEFORE INSERT OR UPDATE OF is_available
- trg_enforce_platform_courier_operating_zone on public.platform_delivery_assignments BEFORE INSERT OR UPDATE OF courier_user_id
- trg_enforce_company_courier_operating_zone on public.delivery_courier_assignments BEFORE INSERT OR UPDATE OF courier_user_id, provider_organization_id

A pg_depend query did not reveal direct routine-to-routine dependencies for these three. This is not a complete PL/pgSQL body-reference proof. Trigger attachments confirm these functions are operational dependencies and must not be dropped.

## Step 2 — Prepare a narrowly scoped privilege correction, without applying it
Created review-only proposal:
supabase/audits/proposals/courier-trigger-function-execute-revoke-review-only-20261221.sql

The three functions currently have proacl IS NULL. Earlier catalog checks established authenticated has private-schema USAGE, so authenticated has effective EXECUTE under PostgreSQL's default PUBLIC function grant. anon lacks private-schema USAGE. The proposal comments out the three targeted REVOKE statements:
- REVOKE EXECUTE ... FROM PUBLIC, anon, authenticated

No global default privileges, schema USAGE, trigger definitions, function owners, security modes, or service_role grants are changed. The file is outside supabase/migrations and is explicitly not executable as-is.

Before considering a real migration, verify in an isolated replay that triggers continue to fire after revocation and that ordinary authenticated writes still enforce attendance and operating-zone rules. Do not infer this from catalog inspection alone.

## Step 3 — Continue recovery of authoritative table creation sources
The checked-in branch history and previous 43-branch scan still do not identify authoritative original creation migrations for:
- ten platform courier/platform delivery core tables
- public.courier_monitoring_events
- public.delivery_handoff_proofs

Current live catalog snapshots contain object definitions or inventory, but they are not authoritative migration history and do not provide a complete dependency-ordered replay package. The company-side analogues are not equivalent to the platform-scoped tables. Do not generate substitute CREATE TABLE statements from partial snapshots or similarly named tables.

Status: source recovery remains open; no recovery migration is safe to write yet.

## Step 4 — Close local replay prerequisites
The current local replay preflight remains fail-closed:
- 256 SQL migration files and duplicate 14-digit migration prefixes remain to be resolved.
- Legacy bootstrap dependencies must be reconciled in order: supabase/schema.sql, supabase/subscriptions.sql, then the earliest subscription/RLS helper migration.
- Ten platform table sources and two supporting relation sources remain unresolved.
- Supabase config keeps migrations disabled pending a complete baseline.
- The existing replay workflow has prior preflight/replay failures; no rerun or manual dispatch was performed in this pass.

Status: local replay prerequisites are not closed. Do not enable migrations or start a claimed full replay until the source baseline and duplicate-version issues are resolved.

## Step 5 — Role-based read tests in an isolated environment
The owner read adapter's Node tests are mocked unit tests only. They validate adapter behavior but do not exercise PostgreSQL grants, RLS, SECURITY DEFINER checks, or real auth.uid() identities.

No isolated local Supabase database with a complete replay baseline is currently available in this workflow. Therefore anon, authenticated non-owner, and platform-owner RPC tests have not been run against a database. Production RPCs were not called. Do not represent this step as passed.

Required tests once the disposable local environment is ready:
1. anon cannot execute any of the five owner read RPCs.
2. authenticated non-owner receives the expected 42501 denial.
3. authenticated platform owner can read each permitted dashboard.
4. missing/expired session cannot reach the adapter RPC layer.
5. no mutation path is invoked by read-only UI methods.

## Overall result
Step 1 completed as a read-only catalog audit.
Step 2 completed as a review-only, commented SQL proposal.
Steps 3 and 4 remain blocked by missing authoritative source history and replay-baseline issues.
Step 5 remains blocked until a disposable local database can be built from a complete baseline.

No production changes, production row reads, paid resources, manual workflows, or main-branch merges were performed.
