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

console.log("Backup workflow safeguards OK: scheduled/manual, encrypted, read-only, B2-backed, Storage metadata inventoried, and restore-gated.");
