# Recovered migration archive

This directory contains SQL recovered from the live Supabase migration ledger and/or the repository's main-replay bootstrap fixtures.

**Do not point Supabase CLI at this directory and do not apply these files.** They are archival source recovery only. The corresponding versions are already recorded in the production migration history. They must not be replayed against production or treated as new migrations.

For the platform courier wallet/payout chain, the four recovered SQL files were compared against `supabase_migrations.schema_migrations.statements` in the live project. SQL text matched after trimming trailing whitespace:

- `20261203232105_add_platform_free_courier_dispatch.sql`
- `20261203232745_free_courier_wallet_and_payouts.sql`
- `20261203233143_exclude_pending_entries_from_available_wallet_balance.sql`
- `20261203233231_serialize_free_courier_payout_requests.sql`

The live production catalog was inspected read-only. No SQL was executed against production by this recovery work.
