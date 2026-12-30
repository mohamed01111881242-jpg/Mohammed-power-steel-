# Maaref migration-history recovery plan — 2026-12-30

## Scope and safety
This is a source-history recovery plan, not an executable migration. Do not rename, delete, merge, or replay any production migration until the Supabase migration ledger and the original applied SQL are available. The repository's `supabase/SETUP.md` says 34 migrations were applied through 2026-11-30 and explicitly warns not to rerun already-applied migrations. The repository currently does not provide a complete source history for that ledger.

## Confirmed timestamp collisions
The following pairs have different contents and different purposes. They are not duplicate copies:

| Version | File | Purpose |
|---|---|---|
| 20261206023000 | `courier_delivery_ratings.sql` | Rating a completed courier delivery and reading rating summary |
| 20261206023000 | `notify_admins_on_courier_support_replies.sql` | Notify platform admins when a courier replies to support |
| 20261206030000 | `courier_demand_insights.sql` | Historical 30-day delivery demand insights |
| 20261206030000 | `courier_support_chat_reliability_and_notifications.sql` | Create/reply support ticket RPCs and best-effort notifications |

The full delivery promotion workflow currently renames the second file in each pair **inside its disposable CI checkout only**:
- `notify_admins_on_courier_support_replies.sql` → version `20261206023001`
- `courier_support_chat_reliability_and_notifications.sql` → version `20261206030001`

That CI-only normalization is not proof that these version numbers are safe for production history. Do not copy the temporary renames back into the production migration directory until the Supabase ledger and applied migration contents are checked.

## Unversioned bootstrap
`20261127_directory_and_profiles.sql` is an 8-digit legacy bootstrap, not a 14-digit migration. The full delivery promotion workflow moves it to `20261127172600_directory_and_profiles.sql` in its disposable checkout only. This preserves the repository file and does not prove that the timestamp is correct for production. Confirm its dependency on `supabase/schema.sql` and its actual production application record before choosing a canonical version.

## Courier relations with no authoritative CREATE TABLE source found
The static replay preflight expects source definitions for:
1. `platform_courier_profiles`
2. `platform_courier_presence`
3. `platform_courier_response_metrics`
4. `platform_courier_operating_hours`
5. `platform_courier_leave_requests`
6. `platform_courier_wallet_ledger`
7. `platform_courier_payout_requests`
8. `platform_delivery_assignments`
9. `platform_delivery_dispatch_attempts`
10. `platform_delivery_events`
11. `courier_monitoring_events`
12. `delivery_handoff_proofs`

References, ALTER TABLE statements, policies, RPC bodies, and catalog summaries are not substitutes for the original CREATE TABLE definitions and full dependency order. Some other relations, such as courier support tickets/messages, have disposable CI bootstrap SQL in the full delivery workflow; that does not provide the 12 missing definitions above.

## Required evidence to unblock replay
1. Export the Supabase migration ledger (version, name, statements/metadata as available) from the intended project.
2. Export the catalog-only schema inventory using `supabase/audits/platform-courier-schema-export-readonly.sql`; review it for sensitive metadata before attaching it to an issue or sharing it.
3. Retrieve the original migration files from the repository history, backups, or deployment artifacts for each missing relation, including constraints, indexes, triggers, RLS policies, grants, and referenced types/functions.
4. Compare each source migration against the applied production ledger. Mark each file as applied, not applied, or unknown; never infer status from the filename alone.
5. Build a disposable replay branch that preserves production migration identity while using clearly labeled CI-only compatibility fixtures for externally provisioned objects.
6. Run full migration replay and role/tenant runtime tests on disposable PostgreSQL. Keep the company onboarding tests separate from production promotion.
7. Only after the evidence is complete, propose any canonical timestamp normalization as a reviewed change, with a before/after mapping and a rollback plan.

## Current state
- Company onboarding branch #95 is synchronized with #89 (11 ahead, 0 behind) but its isolated workflow fails at preflight before PostgreSQL starts.
- JavaScript syntax validation passed; no SQL replay was executed in that run.
- The read-only schema export query has been committed on the audit branch but has not been executed against Supabase.
- No production database was queried or changed by this work. No migration was applied, no PR merged, and no deployment was made.
