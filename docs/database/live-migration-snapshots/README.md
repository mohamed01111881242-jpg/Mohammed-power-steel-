# Live applied migration snapshots — 10 December 2026

**ARCHIVE ONLY. DO NOT RUN THESE FILES AS MIGRATIONS.**

These JSON files preserve SQL statement text retained in the connected Supabase project's `supabase_migrations.schema_migrations` table for applied migration versions that have no same-version SQL file in the development branch.

- Project reference: `llkxjglbxxsrhagjfhqx`
- Captured: 10 December 2026
- Source: `supabase_migrations.schema_migrations`
- Recovered versions: 117
- Total SQL characters: 573,940
- Each entry includes version, migration name, statement count, and MD5 of the first retained statement.
- Supabase reports one retained statement string per recovered version in this snapshot.

The retained `statements` are the SQL text that was executed and recorded by Supabase. They may omit comments or original file formatting, so they are not guaranteed to be byte-for-byte copies of the original developer migration files. These snapshots are evidence for schema reconciliation and review only.

Do not copy them into `supabase/migrations`, do not run them through SQL Editor, and do not use `db push` from this archive. Reconciliation requires reviewing dependencies, comparing the current live schema, and preserving the original applied version history.
