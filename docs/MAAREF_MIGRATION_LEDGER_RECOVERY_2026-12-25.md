# Production migration ledger recovery — 25 December 2026

## Source and method

The production Supabase migration ledger `supabase_migrations.schema_migrations` was queried using SELECT statements only. Its `version`, `name`, and `statements[1]` columns contain the original SQL statement for every applied migration.

Read-only checks established:
- 415 rows and 415 unique 14-digit versions.
- 0 blank or filename-unsafe names.
- 0 rows with empty or missing statements.
- Exactly one stored SQL statement per migration.
- Total stored SQL: 2,048,047 bytes.
- First version: 20261127172531.
- Last version: 20261219195128.

## Reconciliation performed on the development branch only

- Rebuilt `supabase/migrations/` from the exact SQL statements stored by production, using each row's original version and name.
- Moved 41 branch-only migration files to `supabase/pending-migrations/` so they are preserved but are not picked up by the standard Supabase migration runner.
- Removed 86 stale migration filenames whose logical names were already applied in production but whose local version prefixes differed.
- Removed 127 noncanonical old paths from the standard migration directory.
- No SQL was applied to production. No migration was executed against any database by this reconciliation.
- `main` was not changed. This commit targets only `reconcile/main-dev-safety-2026-12-24`.

## Important next gate

This restores the historical source files exactly as recorded by the production migration ledger. Before any future `db push` or deployment, run the full 415-file sequence on a disposable PostgreSQL 17 database, then review the 41 pending files separately and promote only intentionally new migrations with fresh versions after the current production head. Do not run `supabase db push` until that validation passes.
