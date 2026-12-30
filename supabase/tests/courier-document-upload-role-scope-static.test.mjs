import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(
  'supabase/migrations/20261231120000_scope_courier_document_uploads_to_registered_couriers.sql',
  'utf8'
);

assert.match(migration, /courier_application_documents_owner_insert[\s\S]*?delivery_courier_profiles cp[\s\S]*?m\.member_role = 'staff'/,
  'company document metadata inserts require a registered courier staff membership');
assert.match(migration, /courier_application_documents_owner_insert[\s\S]*?m\.organization_id = public\.courier_application_documents\.organization_id/,
  'company document metadata is scoped to the courier selected organization');
assert.match(migration, /courier_application_documents_storage_insert[\s\S]*?delivery_courier_profiles cp[\s\S]*?m\.member_role = 'staff'/,
  'private storage uploads require a registered company courier, not a generic company member');
assert.match(migration, /courier_application_documents_storage_insert[\s\S]*?storage\.foldername\(name\)\)\[1\] = \(select auth\.uid\(\)\)::text/,
  'private object path remains restricted to the authenticated courier UUID');
assert.match(migration, /organization_id is null[\s\S]*?platform_courier_profiles/,
  'independent platform couriers retain their own-document upload path');
assert.match(migration, /bucket_id = 'courier-application-documents'/,
  'the tightened policy is limited to the private courier application bucket');

const runtime = readFileSync(
  'supabase/tests/courier-document-upload-role-scope-runtime.test.sql',
  'utf8'
);
assert.match(runtime, /courier_application_documents_owner_insert[\s\S]*?member_role[\s\S]*?delivery_courier_profiles/,
  'runtime catalog test verifies registered courier staff scope for metadata inserts');
assert.match(runtime, /courier_application_documents_storage_insert[\s\S]*?member_role[\s\S]*?delivery_courier_profiles[\s\S]*?foldername/,
  'runtime catalog test verifies registered courier staff and owner-folder scope for storage uploads');

console.log('Courier document upload role-scope static safeguards passed.');
