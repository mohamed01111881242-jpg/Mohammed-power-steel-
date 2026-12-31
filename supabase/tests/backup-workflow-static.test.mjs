import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const workflow = await readFile(".github/workflows/maaref-supabase-backup.yml", "utf8");
const exporter = await readFile("scripts/backup-supabase-assets.mjs", "utf8");
const runbook = await readFile("docs/MAAREF_BACKUP_DISASTER_RECOVERY.md", "utf8");

for (const required of [
  "workflow_dispatch:",
  'cron: "15 2 * * *"',
  "--role-only",
  "database/schema.sql",
  "--data-only",
  "backup-supabase-assets.mjs",
  "gpg --batch",
  "--cipher-algo AES256",
  "B2_S3_ENDPOINT",
  "head-object",
  "sha256sum -c",
  "remote_hash",
  "maaref-backups-2026",
  "if: always()"
]) assert.ok(workflow.includes(required), "Missing backup workflow safeguard: " + required);

for (const forbidden of ["supabase db push", "apply_migration", "DROP DATABASE", "restore_project"]) {
  assert.ok(!workflow.includes(forbidden), "Backup workflow must not contain production mutation: " + forbidden);
}

for (const required of [
  "/storage/v1/bucket",
  "/storage/v1/object/list/",
  "/storage/v1/object/authenticated/",
  "/auth/v1/admin/users",
  "mode: 0o600"
]) assert.ok(exporter.includes(required), "Missing read-only export feature: " + required);

for (const required of [
  "NOT a complete Auth backup",
  "separate disposable Supabase project",
  "mandatory before any production change",
  "offline copy",
  "never target production",
  "https://s3.us-east-005.backblazeb2.com",
  "maaref-backups-2026"
]) assert.ok(runbook.includes(required), "Missing restore-gate limitation: " + required);

console.log("Backup workflow safeguards OK: scheduled/manual, encrypted, B2 download-back SHA-256 verified, read-only, and restore-gated.");
