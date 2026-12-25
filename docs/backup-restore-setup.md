# External encrypted database backup and restore

## Workflow

Run `.github/workflows/encrypted-external-backup-restore.yml` manually after configuring repository Actions secrets. The workflow:

1. Exports Supabase-filtered roles, public schema/data, and user-defined Auth/Storage policies, triggers, and RLS activation settings using Supabase CLI.
2. Exports Auth records and Storage bucket/object metadata separately with `pg_dump`, because the Supabase CLI dump excludes managed schemas by default. It excludes local-managed Auth migration/instance rows and ephemeral OAuth flow-state rows so they do not collide with the fresh local stack.
3. Captures exact row counts for public tables plus `auth.users`, `storage.buckets`, and `storage.objects`.
4. Creates a SHA-256 manifest and encrypts the archive with GPG AES-256.
5. Uploads the encrypted archive to a private S3-compatible bucket, downloads the same object, and compares the bytes.
6. Decrypts the downloaded copy, verifies archive checksums, restores into a fresh local Supabase stack, and compares row counts.
7. Stops the disposable stack and removes plaintext temporary files.

## Required GitHub Actions secrets

Set these in repository Settings → Secrets and variables → Actions. Never paste them into chat or commit them.

- `SUPABASE_DB_URL`: database connection string. Prefer the Supabase session pooler if the runner cannot use direct IPv6 connectivity.
- `BACKUP_S3_ENDPOINT`: S3-compatible endpoint URL (for example, the endpoint shown by the selected storage provider).
- `BACKUP_S3_BUCKET`: private bucket name.
- `BACKUP_S3_ACCESS_KEY_ID`: scoped key with object upload/download access to this bucket only.
- `BACKUP_S3_SECRET_ACCESS_KEY`: matching secret key.
- `BACKUP_ENCRYPTION_PASSPHRASE`: strong, independently stored passphrase. Keep a recovery copy outside GitHub.

Use a dedicated private bucket and least-privilege credentials. Do not use a public bucket or reuse the Supabase database password as the encryption passphrase.

## Recovery scope and limitations

This workflow validates a **logical database backup and restore**, including user rows and Auth/Storage metadata represented in the database. It does not yet constitute full platform disaster recovery. Supabase-managed Auth/Storage schema definitions are recreated by the local stack; the dump captures user-defined policies and triggers, but not Supabase project settings.

Not included in this workflow:
- Binary Storage object contents (the files themselves), even though Storage object metadata is included.
- Deployed Edge Function runtime state or secrets.
- Vault secrets, SMTP/provider configuration, custom domains, JWT signing secrets/API keys.
- Re-activation of pg_cron jobs.

Those components require separate export/recovery procedures and separate credentials. A green database restore does not prove those platform components are restored.

## Safe operating boundary

The workflow reads the production database only. It does not apply migrations, write to production, create/delete production users, or merge to `main`. Restore occurs only in a disposable local Supabase stack on the GitHub runner.
