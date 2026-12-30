import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync('supabase/migrations/20261230190000_universal_courier_approval_and_private_documents.sql', 'utf8');
const courier = readFileSync('courier.html', 'utf8');

assert.match(migration, /courier_platform_approval_status text not null default 'pending'/,
  'company courier memberships default to pending platform approval');
assert.match(migration, /update public\.memberships[\s\S]*?o\.account_type = 'delivery_company'/,
  'existing delivery-company couriers are not grandfathered into approval');
assert.match(migration, /create table if not exists public\.courier_application_documents/,
  'application document metadata is stored separately');
assert.match(migration, /'courier-application-documents'[\s\S]*?public = false/,
  'application documents use a private storage bucket');
assert.match(migration, /file_size_limit[\s\S]*?10485760/,
  'document upload size is capped at 10 MiB');
assert.match(migration, /courier_application_documents_storage_insert[\s\S]*?storage\.foldername\(name\)\)\[1\][\s\S]*?auth\.uid\(\)/,
  'upload path is scoped to the authenticated courier');
assert.match(migration, /courier_application_documents_storage_read[\s\S]*?admin_check_platform_permission\('couriers\.read'\)/,
  'only the owner or authorized platform staff can read private documents');
assert.match(migration, /enforce_delivery_company_courier_platform_approval[\s\S]*?new\.is_available[\s\S]*?v_approval is distinct from 'approved'/,
  'company courier availability is blocked until platform approval');
assert.match(migration, /delivery_company_courier_platform_approval_assignment[\s\S]*?before insert or update of status on public\.delivery_courier_assignments/,
  'company courier task offers and transitions are blocked server-side');
assert.match(migration, /admin_review_company_courier_approval[\s\S]*?couriers\.manage/,
  'only authorized platform admins can approve company couriers');
assert.match(migration, /admin_list_courier_application_documents[\s\S]*?couriers\.read/,
  'document metadata is available to authorized reviewers only');
assert.match(courier, /approval_status!=='approved'/,
  'existing independent courier portal hides availability before approval');

assert.match(migration, /verify_courier_application_document_object[\\s\\S]*?storage\\.objects[\\s\\S]*?before insert on public\\.courier_application_documents/,
  'document metadata cannot be forged without a real stored object');
console.log('Universal courier approval and private-document static safeguards passed.');
