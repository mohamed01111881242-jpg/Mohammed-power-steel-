import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const workflow = readFileSync('.github/workflows/encrypted-external-backup-restore.yml', 'utf8');
const docs = readFileSync('docs/backup-restore-setup.md', 'utf8');

assert.match(workflow, /workflow_dispatch:/, 'backup rehearsal must remain manual');
assert.doesNotMatch(workflow, /^\s+push:/m, 'backup must not run automatically on source pushes');

for (const secret of [
  'SUPABASE_DB_URL',
  'BACKUP_S3_ENDPOINT',
  'BACKUP_S3_BUCKET',
  'BACKUP_S3_ACCESS_KEY_ID',
  'BACKUP_S3_SECRET_ACCESS_KEY',
  'BACKUP_ENCRYPTION_PASSPHRASE'
]) {
  assert.ok(workflow.includes(secret), `missing required secret reference: ${secret}`);
}

assert.match(workflow, /--schema=auth[\s\\]*--exclude-table=auth\.schema_migrations[\s\\]*--exclude-table=auth\.instances[\s\\]*--exclude-table=auth\.flow_state/, 'Auth dump must include durable records while excluding local-managed/ephemeral rows');
assert.match(workflow, /--table=storage\.buckets[\s\\]*--table=storage\.objects/, 'Storage metadata dump must include buckets and objects');
assert.match(workflow, /CREATE \(POLICY\|TRIGGER\|OR REPLACE TRIGGER\|CONSTRAINT TRIGGER\)/, 'custom Auth/Storage triggers and policies must be extracted');
assert.match(workflow, /ENABLE ROW LEVEL SECURITY/, 'custom RLS activation must be retained');
assert.match(workflow, /FORCE ROW LEVEL SECURITY/, 'custom FORCE RLS settings must be retained');

const privilegeBlock = workflow.match(/cat > "\$WORK\/privileges\.sql" <<'SQL'([\s\S]*?)\n\s*SQL/);
assert.ok(privilegeBlock, 'restore privilege preparation block must exist');
assert.match(privilegeBlock[1], /REVOKE ALL ON TABLES FROM anon, authenticated/i);
assert.match(privilegeBlock[1], /REVOKE ALL ON SEQUENCES FROM anon, authenticated/i);
assert.match(privilegeBlock[1], /REVOKE ALL ON FUNCTIONS FROM anon, authenticated/i);
const privilegeSql = privilegeBlock[1]
  .split('\\n')
  .filter(line => !line.trim().startsWith('--'))
  .join('\\n');
assert.doesNotMatch(privilegeSql, /service_role/i, 'must not revoke service_role defaults');

for (const file of ['auth-data.sql', 'storage-metadata-data.sql', 'custom-auth-storage.sql']) {
  assert.ok(workflow.includes(file), `backup archive/restore must include ${file}`);
}

const authRestore = workflow.indexOf('--file "$RESTORE/auth-data.sql"');
const publicRestore = workflow.indexOf('--file "$RESTORE/data.sql"');
const storageRestore = workflow.indexOf('--file "$RESTORE/storage-metadata-data.sql"');
assert.ok(authRestore >= 0 && authRestore < publicRestore && publicRestore < storageRestore, 'restore order must load Auth, public data, then Storage metadata');

assert.match(workflow, /--single-transaction/, 'restore must be transactional');
assert.match(workflow, /sha256sum -c SHA256SUMS/, 'downloaded archive checksums must be verified');
assert.match(workflow, /diff -u "\$RESTORE\/source-counts\.tsv" "\$RESTORE\/target-counts\.tsv"/, 'restore must compare source and target row counts');
assert.doesNotMatch(workflow, /supabase (db push|migration up|functions deploy)/, 'backup workflow must not mutate production');
assert.match(docs, /Binary Storage object contents/, 'docs must state that binary Storage files are excluded');

console.log('PASS: encrypted backup workflow remains manual, read-only at source, includes durable Auth/Storage metadata, preserves least-privilege defaults, and verifies isolated restore.');
