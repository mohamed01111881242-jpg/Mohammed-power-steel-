# Maaref backup and disaster-recovery runbook

## Safety boundary
The workflow is export-only: it does not run migrations, SQL writes, deploys, or change project settings. A successful upload is not proof of recoverability. A restore drill on a separate disposable Supabase project is mandatory before any production change.

## Backup layers
1. Supabase CLI logical exports: custom roles, schema, and application data.
2. Supabase Storage API: bucket metadata and object bytes.
3. Auth recovery inventory: paginated user records and metadata. It is NOT a complete Auth backup: passwords, sessions, MFA secrets, provider configuration, SMTP settings, OAuth secrets, redirect URLs, and project-level Auth settings are not exported.
4. Versioned migrations and Edge Function source from the checked-out Git commit.
5. AES-256 encrypted archive uploaded to the private Backblaze B2 bucket `maaref-backups-2026` in region `us-east-005`, followed by download-back SHA-256 verification.
6. Download an additional encrypted offline copy from B2 to a separate device/account. B2 alone is not an independent second security domain.

## Required GitHub Actions secrets
Create these as repository Actions secrets. Never put values in source code, PR comments, issues, or chat:
- `SUPABASE_DB_URL`: connection URI from Supabase Connect. Prefer direct connection; use Session Pooler if runner/network cannot use IPv6.
- `SUPABASE_URL`: project HTTPS URL.
- `SUPABASE_SERVICE_ROLE_KEY`: highly privileged key used only for read-only Storage/Auth export.
- `B2_S3_ENDPOINT`: `https://s3.us-east-005.backblazeb2.com`.
- `B2_APPLICATION_KEY_ID`: Backblaze application key ID.
- `B2_APPLICATION_KEY`: application key limited to read/write on this one private bucket.
- `B2_BUCKET`: `maaref-backups-2026`.
- `BACKUP_ENCRYPTION_PASSPHRASE`: random value of at least 24 characters; store a separate offline copy. Losing it makes backups unreadable.

Do not make the bucket public. Do not reuse a website assets bucket. Suggested lifecycle retention: 7 daily, 4 weekly, and 12 monthly archives. Configure lifecycle in B2 separately; this workflow does not set bucket policy or retention.

## Execution
GitHub Actions workflow `Maaref encrypted Supabase backup` runs daily at 02:15 UTC and supports manual dispatch. It fails closed if any required secret is missing. The first run tests export and upload only.

Database exports follow the official Supabase CLI sequence:
- `roles.sql` using `--role-only`
- `schema.sql`
- `data.sql` using `--data-only --use-copy`

Supabase CLI excludes managed schemas from its schema dump. Auth user inventory and Storage object bytes are exported separately. Storage metadata alone does not preserve the actual files.

## Restore drill — required gate
1. Create a separate disposable Supabase project; never target production.
2. Download encrypted B2 archive and checksum; the workflow downloads the uploaded object and compares its SHA-256 with the local checksum. Verify again before decrypting.
3. Decrypt using the offline passphrase and verify internal SHA256SUMS.
4. Restore roles, schema, and data following the current official Supabase CLI guide. Review default privileges, extensions, and managed platform dependencies first.
5. Restore Storage buckets/objects using a reviewed isolated restore process; never blindly overwrite production objects.
6. Reconcile Auth user inventory. Recreate/verify test accounts and document that passwords, sessions, MFA, providers, SMTP/OAuth and project settings need separate recovery steps.
7. Run schema/migration consistency, RLS/tenant isolation, Storage access, Auth login, and application smoke tests against the disposable project.
8. Record duration, missing data/objects/users/settings, counts, and test results. Fix gaps and repeat until clean.

Do not create an automatic restore workflow with production credentials. Restore remains a deliberate manual operation on an isolated project.

## Limitations and release gate
- Not point-in-time recovery; changes since the last successful backup may be lost.
- Auth export is a user inventory, not a credential/session/MFA backup.
- Auth provider settings, SMTP/OAuth secrets, Edge Function secrets, Cloudflare Worker secrets, and external payment/map provider settings need a separate secure owner-held inventory.
- B2 and offline copy must be in separate account/security failure domains.
- A green backup run proves export, encryption, upload, object-size check, and download-back SHA-256 equality only. A successful restore drill on a separate project is mandatory before PR #114 merge, production migrations, or live deployment.
- Never upload plaintext dumps, unencrypted archives, DB passwords, or service-role keys as GitHub artifacts or repository files.
