# Production schema-only export recovery runbook

Date: 2026-12-21
Target: authorized schema-only export from the existing Supabase production project
Purpose: recover authoritative DDL for isolated replay; **not** to modify production.

## Current execution finding

The connected Supabase tools available in this session support read-only SQL/catalog queries and migration listing, but do not expose a `pg_dump`/schema-export operation or a downloadable database dump. The GitHub Actions artifact inventory pages checked during this investigation contain deployment-site bundles and APK bundles; no schema/database/migration dump artifact was present. Repository search also found no existing `supabase db dump` or `pg_dump` automation.

Therefore no schema export has been fabricated from catalog fragments. A real schema-only dump still needs to be produced by an authorized Supabase CLI environment or the original CI environment.

## Approved export command

Run from an authorized workstation or secured CI runner with Supabase CLI authenticated and linked to the existing project:

```sh
supabase link --project-ref l lkxjglbxxsrhagjfhqx
supabase db dump --remote -f supabase/audits/production-schema-only.sql
```

Correct project reference (without spacing): `llkxjglbxxsrhagjfhqx`.

The export is schema-only by default. Do **not** add `--data-only`, and do not export customer/order/business data. Do not put the database password, access token, or connection string in Git, logs, workflow output, or this repository. Use the CLI's secure authentication/secret store.

Supabase CLI documentation: https://supabase.com/docs/reference/cli/supabase-config (see `supabase db dump`); the current backup guide also documents schema-only backup: https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore.

## Required validation before accepting the dump

- Confirm the dump command's target is the expected project reference before execution.
- Confirm the output is SQL DDL and contains no customer/business row data.
- Confirm all relevant custom schemas are represented, especially `public`, `commercial`, and `private`.
- Confirm table definitions, constraints, indexes, sequences, views, functions, triggers, RLS policies, grants, and function ACLs are present.
- Record CLI version, export timestamp, file SHA-256, and schema names.
- Compare the exported object inventory with the production catalog snapshot and migration ledger.
- Keep the export private until reviewed; it may contain security-sensitive function bodies and permission design.

## After receipt

1. Store the schema-only SQL as a protected audit input, not as a migration to production.
2. Compare it with the branch's existing bootstrap and migration files.
3. Recover the missing platform-courier DDL from authoritative source, preserving exact dependencies and ordering.
4. Build a disposable local database using only the recovered source and synthetic data.
5. Run RLS/ACL negative tests before any owner-console write operations are enabled.

## Explicit non-actions

No production DDL/DML was run. No migration ledger rows were changed. No Supabase paid branch was created. No workflow was manually dispatched or rerun. No schema was reconstructed by guessing.
