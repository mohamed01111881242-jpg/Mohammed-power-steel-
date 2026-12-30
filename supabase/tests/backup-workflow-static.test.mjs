import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const workflow = await readFile(".github/workflows/maaref-supabase-backup.yml", "utf8");
const exporter = await readFile("scripts/backup-supabase-assets.mjs", "utf8");
const runbook = await readFile("docs/MAAREF_BACKUP_DISASTER_RECOVERY.md", "utf8");

for (const required of [
  "workflow_dispatch:",
  'cron: "15 2 * * *"',
  "--role-only",
  "--schema supabase_migrations",
  "history_schema.sql",
  "history_data.sql",
  "database/schema.sql",
  "--data-only",
  "backup-supabase-assets.mjs",
  "managed-schema-policies.json",
  "schemaname IN ('auth', 'storage')",
  "pg_policies",
  "postgresql-client",
  "gpg --batch",
  "--cipher-algo AES256",
  "B2_ENDPOINT",
  "B2_REGION",
  "head-object",
  "if: always()"
]) assert.ok(workflow.includes(required), "Missing backup workflow safeguard: " + required);

for (const forbidden of ["supabase db push", "apply_migration", "DROP DATABASE", "restore_project", "R2_ACCOUNT_ID"]) {
  assert.ok(!workflow.includes(forbidden), "Backup workflow must not contain production mutation or obsolete provider setting: " + forbidden);
}

for (const required of [
  "/storage/v1/bucket",
  "/storage/v1/object/list/",
  "/storage/v1/object/authenticated/",
  "/auth/v1/admin/users",
  "mode: 0o600",
  "object_manifest",
  "metadata: e.metadata"
]) assert.ok(exporter.includes(required), "Missing read-only export feature: " + required);

for (const required of [
  "NOT a complete Auth backup",
  "separate disposable Supabase project",
  "mandatory before any production change",
  "offline copy",
  "never target production",
  "Managed-schema RLS policy inventory",
  "managed-schema-policies.json",
  "Backblaze B2",
  "no credit card required"
]) assert.ok(runbook.includes(required), "Missing restore-gate limitation: " + required);


assert.ok(exporter.includes('s === "."') && exporter.includes('s === ".."') && exporter.includes('s.includes("/")') && exporter.includes('s.includes("\\\\" )'),
  "Storage object path segments reject traversal and embedded separators");
assert.match(exporter, /perPage = 1000[\s\S]*?page >= 1000/,
  "Auth user export is paginated and has a hard safety limit");
assert.match(exporter, /passwords, sessions, MFA secrets, or Auth provider settings/,
  "Auth export explicitly excludes credential and session secrets");
assert.match(exporter, /writeFile\(path\.join\(authDir, "users\.json"\), JSON\.stringify\(users, null, 2\), \{ mode: 0o600 \}\)/,
  "Auth export files are written with owner-only permissions");
assert.match(exporter, /writeFile\(path\.join\(root, "export-manifest\.json"\), JSON\.stringify\(manifest, null, 2\), \{ mode: 0o600 \}\)/,
  "export manifest is written with owner-only permissions");

const encryptAt = workflow.indexOf("Encrypt archive before upload");
const uploadAt = workflow.indexOf("Upload encrypted archive to private Backblaze B2");
assert.ok(encryptAt >= 0 && uploadAt > encryptAt,
  "encrypted archive must be created before the B2 upload step");
assert.ok(!workflow.includes('aws s3 cp "$RUNNER_TEMP/maaref-backup.tar.gz"'),
  "plaintext tar archive must never be uploaded to B2");
assert.match(workflow, /head-object[\s\S]*?ContentLength/,
  "uploaded encrypted archive size is verified against the local archive");

console.log("Backup workflow safeguards OK: scheduled/manual, encrypted, read-only, B2-backed, Storage metadata inventoried, and restore-gated.");
