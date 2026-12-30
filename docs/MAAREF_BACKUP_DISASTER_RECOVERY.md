# Maaref backup and disaster-recovery runbook

## Safety boundary
The workflow is export-only: it does not run migrations, SQL writes, deploys, or change project settings. A successful upload is not proof of recoverability. A restore drill on a separate disposable Supabase project is mandatory before any production change.

## Backup layers
1. Supabase CLI logical exports: custom roles, schema, and application data.
2. Supabase Storage API: bucket metadata, object bytes, and a per-object manifest preserving paths, sizes, available object metadata, and timestamps.
3. Managed-schema RLS policy inventory: read-only snapshot of policies on managed Auth and Storage tables, captured separately because managed schemas are excluded from the normal schema dump. Treat this as a recovery reference; review and recreate policies deliberately on the disposable target.
4. Auth recovery inventory: paginated user records and metadata. It is NOT a complete Auth backup: passwords, sessions, MFA secrets, provider configuration, SMTP settings, OAuth secrets, redirect URLs, and project-level Auth settings are not exported.
5. Versioned migrations and Edge Function source from the checked-out Git commit.
6. AES-256 encrypted archive uploaded to a private Backblaze B2 bucket with SHA-256 checksum.
7. Download an additional encrypted offline copy from B2 to a separate device/account. B2 alone is not an independent second security domain.

## Free storage provider: Backblaze B2
Backblaze offers 10 GB of always-free B2 storage, free transactions, and no credit card required to create an account. Its S3-compatible API works with the AWS CLI already used by this workflow. Keep the bucket private.
- Sign up: https://www.backblaze.com/sign-up/s3
- Official setup guide: https://www.backblaze.com/docs/cloud-storage-get-started-with-a-backblaze-integration
- Official pricing: https://www.backblaze.com/cloud-storage/pricing

The bucket's S3 endpoint and region must match the bucket region shown in Backblaze. The 10 GB free allowance is not unlimited; monitor stored size and stay within the allowance to avoid charges.

## Required GitHub Actions secrets
Create these as repository Actions secrets. Never put values in source code, PR comments, issues, or chat:
- `SUPABASE_DB_URL`: connection URI from Supabase Connect. Prefer direct connection; use Session Pooler if runner/network cannot use IPv6.
- `SUPABASE_URL`: project HTTPS URL.
- `SUPABASE_SERVICE_ROLE_KEY`: highly privileged key used only for read-only Storage/Auth export.
- `B2_ENDPOINT`: full HTTPS S3 endpoint shown for the bucket, e.g. `https://s3.us-west-004.backblazeb2.com`.
- `B2_REGION`: region identifier from the bucket endpoint, e.g. `us-west-004`.
- `B2_KEY_ID`: Backblaze application key ID.
- `B2_APPLICATION_KEY`: Backblaze application key limited to this private bucket with list/read/write permissions only; do not grant delete or bucket-administration permissions.
- `B2_BUCKET`: private bucket name.
- `BACKUP_ENCRYPTION_PASSPHRASE`: random value of at least 24 characters; store a separate offline copy. Losing it makes backups unreadable.

Do not make the bucket public. Do not reuse a website assets bucket. Suggested lifecycle retention: 7 daily, 4 weekly, and 12 monthly archives. Configure lifecycle in B2 separately; this workflow does not set bucket policy or retention. Use unique timestamped object keys and, where supported, enable versioning/Object Lock to reduce accidental deletion or overwrite risk.

## Execution
GitHub Actions workflow `Maaref encrypted Supabase backup` runs daily at 02:15 UTC and supports manual dispatch. It fails closed if any required secret is missing. The first run tests export and upload only.

Database exports follow the official Supabase CLI sequence:
- `roles.sql` using `--role-only`
- `schema.sql`
- `data.sql` using `--data-only --use-copy`
- `history_schema.sql` and `history_data.sql` for the Supabase migration ledger schema and rows
- `managed-schema-policies.json` with Auth and Storage RLS policy definitions from `pg_policies`

Supabase CLI excludes managed schemas from its schema dump. Auth user inventory and Storage object bytes are exported separately. The Storage manifest records each object path, byte size, available metadata, and timestamps; verify content-type/cache-control and any custom metadata during the restore drill because API metadata fields may vary by object and Storage API version.

## Restore drill — required gate
1. Create a separate disposable Supabase project; never target production.
2. Download encrypted B2 archive and checksum; verify SHA-256 before decrypting.
3. Decrypt using the offline passphrase and verify internal SHA256SUMS.
4. Restore roles, schema, and data following the current official Supabase CLI guide. Review default privileges, extensions, and managed platform dependencies first. Restore migration-ledger schema/data separately only after verifying the target migration history is empty and the ledger contents match the archived source.
5. Restore Storage buckets/objects using a reviewed isolated restore process; use the policy inventory as a reference to recreate and test Storage RLS policies. Never blindly overwrite production objects or policies.
6. Reconcile Auth user inventory. Recreate/verify test accounts and document that passwords, sessions, MFA, providers, SMTP/OAuth and project settings need separate recovery steps.
7. Run schema/migration consistency, RLS/tenant isolation, Storage access, Auth login, and application smoke tests against the disposable project.
8. Record duration, missing data/objects/users/settings, counts, and test results. Fix gaps and repeat until clean.

Do not create an automatic restore workflow with production credentials. Restore remains a deliberate manual operation on an isolated project.

## Limitations and release gate
- Not point-in-time recovery; changes since the last successful backup may be lost.
- Auth export is a user inventory, not a credential/session/MFA backup.
- Auth provider settings, SMTP/OAuth secrets, Edge Function secrets, Cloudflare Worker secrets, and external payment/map provider settings need a separate secure owner-held inventory.
- B2 and offline copy must be in separate account/security failure domains.
- A green backup run proves export and upload only. A successful restore drill on a separate project is mandatory before PR #114 merge, production migrations, or live deployment.
- Never upload plaintext dumps, unencrypted archives, DB passwords, or service-role keys as GitHub artifacts or repository files.
