# Seven-stage owner dashboard readiness execution checkpoint — 2026-12-21

## Safety boundary
All work in this checkpoint was limited to repository inspection/changes on `feature/maaref-commercial-platform` and read-only production catalog inspection. No production DDL/DML/grants/RLS/function/trigger changes; no production rows read; no manual workflow dispatch/rerun; no paid resources; no merge to main.

Branch heads observed after the repository change:
- feature/maaref-commercial-platform: 628036d2d04b4c6e9c44c811d526064d878be981
- main: 8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57

## Seven stages and outcomes

### 1. Recover and reconcile missing courier schema sources
Progress: partial, source still blocked.
- Read-only catalog details are documented for ten platform courier core tables and the two shared support tables `courier_monitoring_events` and `delivery_handoff_proofs`.
- The current branch's full recursive tree contains 256 SQL migration files.
- Targeted GitHub code search on the repository default branch returned no source matches for the two support relations or their trigger helpers. This is not conclusive historical proof; repository search indexing may be incomplete.
- Earlier 43-branch scan found no authoritative original platform-courier foundation migration.
- The existing catalog snapshots are evidence, not migration sources. No CREATE TABLE migration was synthesized from them.

### 2. Resolve migration ordering and duplicate versions
Progress: blockers precisely identified; no renumbering applied.
- Two duplicate version groups remain:
  - 20261206023000: courier_delivery_ratings.sql and notify_admins_on_courier_support_replies.sql
  - 20261206030000: courier_demand_insights.sql and courier_support_chat_reliability_and_notifications.sql
- Renumbering without dependency/order analysis could alter historical migration semantics. No filename was changed.
- `supabase/config.toml` still keeps `[db.migrations] enabled = false`.

### 3. Establish a complete local replay baseline
Blocked.
- Bootstrap order remains schema.sql, subscriptions.sql, then historical migrations and the one-time directory/profile bootstrap.
- SETUP.md records incomplete historical migration source history.
- Ten platform courier relations and two shared support relations still lack authoritative CREATE TABLE source in migrations.
- No clean-room baseline is available.

### 4. Run the isolated local Supabase replay
Blocked by environment and source prerequisites.
- Runtime check in the execution container found Node 22 and Python 3 only; Docker, Supabase CLI, psql, pg_dump, and Docker socket were unavailable.
- No local Supabase database was started and no SQL replay was claimed.
- Existing CI preflight is fail-closed; prior replay failures remain historical evidence, not a passing run.

### 5. Run role-based owner read RPC tests
Not run; dependent on stage 4.
- Existing Node adapter tests use a mocked client only.
- No live isolated database/identity matrix was available.
- No production RPC was called.
- Required roles remain anon, authenticated non-owner, and authenticated platform owner for all five read-only owner RPCs.

### 6. Wire owner dashboard read-only UI to the adapter
Not started; intentionally gated by stage 5.
- The owner command-center HTML is a localStorage preview and has no verified Supabase client/session/backend wiring.
- Connecting the UI before real role-based tests would expose screens to unverified authorization behavior.
- No UI changes were made and no live connection is claimed.

### 7. Verify owner dashboard operations and write controls
Not started; intentionally gated by stages 5–6.
- No CRUD, invoice issuance, tenant changes, or permission changes were enabled.
- After read-only integration passes, write operations require a separate RLS/authorization/audit review and isolated write tests with synthetic records.
- No commercial readiness or production launch claim is made.

## Change completed in this checkpoint
Updated `supabase/audits/replay_preflight.py` to require authoritative CREATE TABLE sources for both shared support relations in addition to the ten platform courier core relations. The check only scans bootstrap SQL and migration SQL; catalog snapshots/audit notes do not satisfy it. This strengthens the fail-closed preflight and prevents a future replay attempt from overlooking the two known missing support tables.

The updated file was fetched back from the feature branch and verified to include both relation names and the renamed expected-relation tuple. This was a source-content verification, not execution of the preflight script or a CI run.

## Current dashboard readiness
The seven stages are not all complete. Stage 1 has better catalog evidence but unresolved source origin; stage 2 has duplicate versions identified but safely unresolved; stages 3–5 are blocked; stages 6–7 remain gated. The current UI remains a preview, not a live owner control center.

## Safe next action
Recover an authoritative historical schema export/source for all twelve relations and their transitive dependencies, then reconcile the two duplicate migration groups. Only after that should the local baseline be assembled and replayed. Do not enable migrations or wire privileged UI actions ahead of the role-based test results.
