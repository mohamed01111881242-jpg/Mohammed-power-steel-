# Live applied migration snapshots — 10 December 2026

**ARCHIVE ONLY. DO NOT RUN THESE FILES AS MIGRATIONS.**

These JSON files preserve SQL statement text retained in the connected Supabase project's `supabase_migrations.schema_migrations` table for applied migration versions that have no same-version SQL file in the development branch.

- Project reference: `llkxjglbxxsrhagjfhqx`
- Captured: 10 December 2026
- Source: `supabase_migrations.schema_migrations`
- Recovered versions without same-version local files: 117
- Additional same-version SQL snapshots: 121
- Total live applied migration statements archived: 238
- Total SQL characters: 573,940
- Each entry includes version, migration name, statement count, and MD5 of the first retained statement.
- Supabase reports one retained statement string per recovered version in this snapshot.

The retained `statements` are the SQL text that was executed and recorded by Supabase. They may omit comments or original file formatting, so they are not guaranteed to be byte-for-byte copies of the original developer migration files. These snapshots are evidence for schema reconciliation and review only.

Do not copy them into `supabase/migrations`, do not run them through SQL Editor, and do not use `db push` from this archive. Reconciliation requires reviewing dependencies, comparing the current live schema, and preserving the original applied version history.


## Archive parts

- `part-01.json` through `part-05.json`: 117 live versions without a same-version local migration file.
- `versioned-01.json` through `versioned-06.json`: 121 live versions that do have a same-version local file. These are included because matching version numbers do not guarantee the checked-in SQL content is identical to the executed SQL.

All 238 applied versions have been captured from the live migration history. This is a statement archive for forensic comparison, not a restored set of original developer migration files.


## Reconciliation manifest

`reconciliation-manifest.json` compares every versioned local migration file against the exact Git blob SHA-1 of the SQL statement stored in Supabase history. It classifies each file as byte-exact, content-different, or local-version-not-in-live. A byte mismatch requires review; it is not by itself proof of a semantic SQL difference.
