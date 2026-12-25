# Maaref production release and recovery runbook

Date: 2026-12-25  
Scope: release preparation only. This document does not authorize production migrations, main merges, Pages publication, Edge Function deployment, or public registration.

## 1. Required release gates

| Gate | Evidence required | Current status |
|---|---|---|
| Canonical database migration replay | Full disposable Supabase replay of every canonical migration plus SQL regressions | 421 migrations + 14 CI bootstraps previously passed; the newly added support regression is awaiting a fresh run |
| Food order creation | Atomic order + items + delivery, rollback, idempotency, concurrent duplicate protection | Proposal suite passed on disposable PostgreSQL; production checkout remains fail-closed |
| Sports/venue booking | Provider/resource setup, availability, reservation, idempotency, cancellation, concurrent slot race, owner/customer isolation, notification outbox | Isolated proposal suite passed; booking tables/RPCs are not present in production yet |
| Support and audit | Requester create/list/reply, staff claim/transfer, internal-note privacy, assignment history, owner-only audit access | New disposable SQL regression added to the migration-chain workflow; execution pending |
| Backup and restore | Encrypted upload/download, decrypt, checksum, restore into a fresh isolated stack, source/target row-count comparison | Static safety test passed; external backup/restore rehearsal not run |
| Security | Targeted review of each exposed SECURITY DEFINER routine and role/tenant boundary | Bounded reviews done; full 303-routine review remains open |
| Monitoring | Cron execution, Edge Function health, database and function error review, alert ownership | Production logs are readable; seven cron jobs are active and show no failed runs in the sampled 24-hour window |
| Domain and TLS | Confirmed hostname, DNS records, certificate issuance/renewal, HTTPS redirect and deployed origin | Not approved/configured in this branch; no root CNAME is present and Pages workflow removes CNAME from its artifact |
| Deployment secrets | Secret names and presence validated in the appropriate GitHub/Supabase secret stores without exposing values | Not verified; never copy secrets into chat or repository |
| Rollback | Known-good frontend commit, prior Edge Function source/version, database restore/recovery point, named operator and decision path | Runbook defined below; actual recovery rehearsal remains open |

## 2. Backup and restore procedure

The manual workflow is .github/workflows/encrypted-external-backup-restore.yml.

It requires these GitHub Actions secrets:
- SUPABASE_DB_URL
- BACKUP_S3_ENDPOINT
- BACKUP_S3_BUCKET
- BACKUP_S3_ACCESS_KEY_ID
- BACKUP_S3_SECRET_ACCESS_KEY
- BACKUP_ENCRYPTION_PASSPHRASE

Use a private S3-compatible bucket and a scoped upload/download key. Keep the encryption passphrase in a separate recovery location. Do not put any secret value in a commit, issue, log, or chat.

The restore target must be a fresh disposable Supabase stack. Accept the rehearsal only when the downloaded encrypted archive decrypts, every SHA-256 check passes, the restore transaction completes, and source/target counts match for public rows, Auth users, and Storage metadata.

Known exclusions: binary Storage object contents, Edge Function runtime deployments, Edge Function secrets, Vault secrets, Auth/provider/SMTP settings, custom domains, JWT/API keys, and pg_cron reactivation. A successful database restore alone is not full disaster recovery. Maintain a separate inventory and recovery procedure for these resources.

## 3. Monitoring and incident triage

Monitor these independent signals:
- PostgreSQL logs and error severity.
- Edge request logs and function runtime logs.
- pg_cron job execution and failed-run counts.
- Notification dispatcher response status and queue age.
- Order/dispatch queue age, booking outbox retries, and unresolved support SLA cases.

At incident start, record the time window, affected service, request/trace IDs, last successful release, and whether data writes occurred. Preserve logs before changing configuration. Do not expose API keys, JWTs, customer addresses, or raw personal data in incident notes.

A green cron job proves scheduler execution only; it does not prove successful delivery to a real Android device. A successful Edge Function HTTP response does not prove that an end-user received a push notification.

## 4. Rollback decision path

1. Frontend regression: stop further releases; identify the last known-good commit; revert the offending commit on the release branch through review; validate the reverted artifact before any Pages deployment.
2. Edge Function regression: disable or gate the affected caller if possible; compare deployed version/source to the last known-good repository commit; redeploy that exact source only after separate release approval; verify health and request behavior.
3. Database migration regression: do not assume a down migration is safe. Stop dependent writes or keep the feature fail-closed; capture the exact migration/version and impact; prefer a reviewed forward-fix. Use point-in-time/database restore only under an incident decision with an isolated rehearsal and explicit production approval.
4. Secret exposure: revoke/rotate the affected secret at its source, update the corresponding secret store, restart/redeploy only the dependent service after approval, and verify the old credential no longer works.
5. DNS/TLS failure: do not switch domains blindly. Restore the last verified DNS target and certificate configuration; validate HTTPS and redirects before reopening traffic.

## 5. Release order

1. Pass disposable migration replay and support/audit SQL regression.
2. Pass the isolated order and booking suites; then complete the missing production-integration review for booking before enabling it.
3. Complete the targeted SECURITY DEFINER/RLS review and resolve confirmed high-risk findings.
4. Configure backup secrets and complete an isolated restore rehearsal.
5. Verify monitoring ownership, alerts, domain/TLS, and deployment secret presence.
6. Produce a release manifest with commit SHA, migration version, workflow run IDs, backup recovery point, and rollback owner.
7. Obtain explicit release approval before merging to main, applying migrations, deploying Pages/Edge Functions, or opening commercial registration.

## 6. Current safety boundary

All current implementation and tests remain on reconcile/main-dev-safety-2026-12-24. Production database reads used for this audit were read-only. No production migration, production data write, main merge, Pages deployment, Edge Function deployment, or Android release was performed.


## 7. Verification update — 2026-12-26

The disposable full migration-chain run 51850573314 completed successfully on the development branch:
- 421 canonical migrations replayed, plus fourteen CI-only bootstrap objects, for 435 recorded migration entries in the disposable database.
- Support ticket lifecycle regression passed: requester create/list, initial public message, requester internal-note denial, staff claim/transfer, internal-note privacy, resolved-case reply denial, assignment audit history, and owner-only audit access.
- The migration replay and support regression ran only against the disposable local PostgreSQL stack. No production migration or write occurred.

Previously recorded isolated suite results remain separate evidence, not production enablement:
- Food order atomic-v2 proposal regression passed on disposable PostgreSQL; production checkout remains fail-closed.
- Sports booking proposal regression passed on disposable PostgreSQL; production booking tables/RPCs remain absent.
- Delivery dispatch static contract passed; a complete database-backed restaurant-order-to-courier-to-delivered journey remains open.
- Browser QR journey passed with mocked QR and tenant fixtures; physical-device camera scan and print acceptance remain open.

Outstanding release gates remain: database-backed delivery integration; real encrypted external backup plus fresh isolated restore (six GitHub Actions secrets and private object storage required); complete exposed-RPC authorization review; actual Android install/login/camera/background notification tests; current Pages/DNS/TLS verification; deployment-secret verification; and an approved release manifest/rollback rehearsal. Production checkout, booking activation, migration deployment, Pages publication, Edge Function deployment, and main merge remain disabled pending separate approval.
