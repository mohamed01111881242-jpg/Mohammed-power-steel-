# Live migration ledger reconciliation — 2026-12-24

## Scope

Read-only comparison between:
- the active Supabase project's `supabase_migrations.schema_migrations` ledger, returned by the Supabase migration-list API;
- SQL files under `supabase/migrations/` in branch `feature/maaref-commercial-platform` at commit `5a132f17146ec5c7660aea4961c185144c42ee6c`.

No database writes, migration application, migration repair, schema replay, or production changes were performed.

## Counts observed

| Measure | Count |
|---|---:|
| Applied migration ledger rows | 415 |
| Current branch migration SQL files | 263 |
| Exact version-prefix matches between file names and ledger | 93 |
| Ledger entries with a source file matching by normalized migration name | 226 |
| Ledger entries with no normalized-name match in current branch | 189 |
| Current branch files with no normalized-name match in live ledger | 39 |

Normalization used for this comparison removes a leading 8–14 digit timestamp and punctuation/case from the migration name. Exact version matching and normalized-name matching are separate measures and must not be added together.

## Interpretation — important

The 189 ledger entries without a normalized-name match are **not yet proven to be lost source files**. They may have been renamed, consolidated, moved to another path, or deleted after application. Similarly, the 39 source files without a normalized-name match may be unapplied proposals, migrations whose recorded names differ, or migrations that need version mapping.

This is a reconciliation gap, not permission to re-run anything. Do not:
- run `supabase/schema.sql` or `database/schema.sql` against production;
- replay any migration just because its filename version does not match the ledger;
- insert/delete rows in the migration ledger;
- use `supabase db push` against production before a reviewed mapping is complete.

## Concrete collision found

Two pairs of files in the current branch share the same 14-digit version prefix:
- `20261206023000_courier_delivery_ratings.sql`
- `20261206023000_notify_admins_on_courier_support_replies.sql`
- `20261206030000_courier_demand_insights.sql`
- `20261206030000_courier_support_chat_reliability_and_notifications.sql`

A Supabase migration ledger version is unique, so these duplicate prefixes make a future ordered migration run ambiguous. The live ledger currently contains differently timestamped entries for `notify_admins_on_courier_support_replies` and `courier_support_chat_reliability_and_notifications`; it does not contain matching names for the other two files in the current ledger response. Do not rename or retimestamp them until their applied status and historical order are verified.

## Source history checks

A targeted GitHub commit-history lookup for eight guessed original paths based on the first live migration versions returned no commits for those exact paths. This does not exhaustively search all historic paths or branches and does not prove the SQL source never existed.

## Required next reconciliation batch

1. Export the complete 415-row ledger to a version/name CSV artifact from the read-only migration-list result.
2. Build a mapping table with columns: live version, live name, current source path, source version prefix, mapping confidence, status, evidence.
3. Search all branches and Git history for renamed/deleted migration sources, not just guessed canonical filenames.
4. Classify each of the 39 unmatched source files as applied under another ledger name, unapplied, superseded, or duplicate/ambiguous.
5. Classify each of the 189 unmatched ledger entries as source recovered, source superseded, historical baseline/squash, or unresolved.
6. Resolve duplicate timestamp prefixes only after the ledger mapping and dependency order are proven.
7. Rehearse the mapped migration sequence against an isolated PostgreSQL database; compare schema objects and run the existing menu, delivery, authorization, and commercial SQL contracts.

## CI work added

A disposable PostgreSQL 17.12 service is used by GitHub Actions to execute two proposal-only smoke tests:
- anonymous ACL removal for the three admin notification RPCs while preserving the public storefront;
- dedicated `notifications.send` permission and allowlist validation.

The successful isolated run is recorded separately. The CI database is temporary and is discarded after the job. It is not a clone of production and does not establish that all 415 historical migrations replay cleanly.
