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

assert.match(migration, /verify_courier_application_document_object[\s\S]*?storage\.objects[\s\S]*?before insert on public\.courier_application_documents/,
  'document metadata cannot be forged without a real stored object');
const hardening = readFileSync('supabase/migrations/20261230235940_harden_company_courier_approval_scope.sql', 'utf8');
assert.match(hardening, /new\.courier_user_id[\s\S]*?new\.provider_organization_id/,
  'assignment approval is checked against the exact delivery company');
assert.match(hardening, /v_company_status is distinct from 'active'/,
  'company-side suspension blocks courier availability and task execution');
assert.match(hardening, /update of status, courier_user_id, provider_organization_id/,
  'assignment reassignments cannot bypass approval by leaving status unchanged');
assert.match(hardening, /update of is_available, organization_id, user_id/,
  'presence identity or organization changes cannot bypass the approval gate');
assert.match(hardening, /join public\.delivery_courier_profiles cp[\s\S]*?cp\.organization_id = m\.organization_id/,
  'admin review queue contains only registered company couriers');
assert.match(hardening, /platform_approved[\s\S]*?platform_rejected[\s\S]*?platform_suspended/,
  'platform decisions have explicit audit event types');
assert.match(hardening, /insert into public\.delivery_courier_profile_events[\s\S]*?previous_status[\s\S]*?review_note/,
  'every platform review decision appends an auditable event');
const documentReview = readFileSync('supabase/migrations/20261230235950_add_courier_document_review_workflow.sql', 'utf8');
assert.match(documentReview, /review_status text not null default 'pending'/,
  'each submitted document starts in a pending review state');
assert.match(documentReview, /admin_review_courier_application_document[\s\S]*?courier_application_document_review_events/,
  'document decisions are written through an authorized admin RPC and audit event');
assert.match(documentReview, /before update or delete on public\.courier_application_document_review_events/,
  'document review audit events are append-only');
assert.match(documentReview, /d\.review_status='approved'[\s\S]*?d\.reviewed_by is not null[\s\S]*?d\.reviewed_at is not null/,
  'courier activation requires individually reviewed documents');
assert.match(readFileSync('admin.html', 'utf8'), /data-courier-document-review[\s\S]*?admin_review_courier_application_document/,
  'admin portal can approve or reject each uploaded document');
assert.match(courier, /review_status,review_note[\s\S]*?بانتظار مراجعة إدارة معارف/,
  'courier portal displays the actual document review state');

const baseApproval = readFileSync('supabase/migrations/20261230190000_universal_courier_approval_and_private_documents.sql', 'utf8');
assert.match(baseApproval, /create trigger platform_courier_documents_required_for_approval[\s\S]*?on public\.platform_courier_profiles[\s\S]*?execute function public\.require_courier_application_documents_before_approval\(\)/,
  'independent courier approval is guarded by the required-document trigger');
assert.match(baseApproval, /create trigger company_courier_documents_required_for_approval[\s\S]*?on public\.memberships[\s\S]*?execute function public\.require_courier_application_documents_before_approval\(\)/,
  'company courier approval is guarded by the required-document trigger');
assert.match(documentReview, /create or replace function public\.require_courier_application_documents_before_approval\(\)/,
  'document review migration preserves the approval guard when replacing its function body');

const allCouriers = readFileSync('supabase/migrations/20261230235960_enforce_all_courier_approval_states.sql', 'utf8');
assert.match(allCouriers, /platform_courier_approval_assignment[\s\S]*?platform_delivery_assignments/,
  'independent courier assignments are protected by a database trigger');
assert.match(allCouriers, /platform_courier_approval_presence[\s\S]*?platform_courier_presence/,
  'independent courier availability is protected by a database trigger');
assert.match(allCouriers, /old\.status not in \('accepted','heading_to_pickup','picked_up','heading_to_customer'\)/,
  'unapproved couriers cannot accept new offers after suspension');
assert.match(allCouriers, /old\.courier_user_id is distinct from new\.courier_user_id/,
  'suspended couriers cannot take over another courier assignment');
assert.match(allCouriers, /if p_decision='rejected'[\s\S]*?set approval_status=case when approval_status='approved' then 'suspended' else 'rejected' end/,
  'rejecting a required document revokes new-task eligibility');
assert.match(allCouriers, /Existing in-progress tasks may still complete/,
  'suspension preserves a safe completion path for already active deliveries');
const taskVisibility = readFileSync('supabase/migrations/20261230235970_hide_unapproved_courier_offers.sql', 'utf8');
assert.match(taskVisibility, /m\.courier_platform_approval_status='approved'[\s\S]*?cp\.company_status='active'/,
  'company courier task lists require platform approval and active company status');
assert.match(taskVisibility, /p\.approval_status='approved'[\s\S]*?a\.status in \('accepted','heading_to_pickup','picked_up','heading_to_customer'\)/,
  'independent courier task lists hide new offers from unapproved accounts but preserve active deliveries');
assert.match(taskVisibility, /لا يمكن عرض مسار مهمة لم يتم قبولها/,
  'couriers cannot open routes for unaccepted offers');

const runtime = readFileSync('supabase/tests/courier-approval-storage-and-rpc-runtime.test.sql', 'utf8');
for (const required of [
  "platform_courier_documents_required_for_approval",
  "company_courier_documents_required_for_approval",
  "platform_courier_profiles",
  "memberships",
  "courier_application_document_review_events",
  "has_function_privilege('anon'",
  "admin_review_courier_application_document",
  "courier_application_documents_storage_insert",
  "courier_application_documents_storage_read",
  "courier_application_documents_storage_delete",
  "not t.tgisdisabled",
  "Required-document approval guards"
]) assert.ok(runtime.includes(required), 'runtime catalog test is missing safeguard: ' + required);

assert.ok(courier.includes("platformApproval!=='approved'") && courier.includes("$('#courierOperations').classList.add('hidden')"),
  'company courier portal hides operational tasks until platform approval is verified');
assert.ok(courier.includes("freeCourierProfile.approval_status!=='approved'"),
  'independent courier portal hides availability until platform approval');
assert.ok(courier.includes("file.size>10*1024*1024") && courier.includes("db.storage.from('courier-application-documents').upload("),
  'courier portal enforces the 10 MiB limit before private document upload');
assert.ok(readFileSync('admin.html', 'utf8').includes("createSignedUrl(d.object_path,120)"),
  'admin document previews use short-lived signed URLs');
assert.match(taskVisibility, /where a\.courier_user_id=\(select auth\.uid\(\)\)/,
  'courier task lists are restricted to the authenticated assigned courier');
assert.match(taskVisibility, /create or replace function public\.get_platform_courier_route\(p_delivery_request_id uuid\)[\s\S]*?a\.courier_user_id=\(select auth\.uid\(\)\)/,
  'route lookup is restricted to the authenticated courier assigned to the request');
assert.match(taskVisibility, /v_status not in \('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered'\)/,
  'route details cannot be opened for a merely offered task');
assert.match(taskVisibility, /case when v_status in \('picked_up','heading_to_customer','delivered'\) then coalesce\(rd\.dropoff_address,h\.dropoff_address\) else null end/,
  'customer destination is withheld until pickup has occurred');
assert.match(taskVisibility, /create or replace function public\.list_my_platform_delivery_tasks\(\)[\s\S]*?p\.approval_status='approved'/,
  'independent courier task feed checks current platform approval');

assert.match(documentReview, /create or replace function public\.admin_review_courier_application_document\([\s\S]*?admin_check_platform_permission\('couriers\.manage'\)/,
  'document review decisions require the platform couriers.manage permission');
assert.match(documentReview, /create function public\.admin_list_courier_application_documents\([\s\S]*?admin_check_platform_permission\('couriers\.read'\)/,
  'document listing requires the platform couriers.read permission');
const adminPortal = readFileSync('admin.html', 'utf8');
assert.match(adminPortal, /admin_list_courier_application_documents[\s\S]*?createSignedUrl\(d\.object_path,120\)/,
  'the admin portal obtains document metadata through the authorized RPC before requesting short-lived previews');
assert.match(adminPortal, /admin_review_courier_application_document[\s\S]*?admin_review_company_courier_approval/,
  'the admin portal routes document and company approval decisions through dedicated server RPCs');

console.log('Universal courier approval and private-document static safeguards passed.');
