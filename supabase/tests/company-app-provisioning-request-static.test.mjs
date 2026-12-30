import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync('supabase/migrations/20261231010000_company_app_provisioning_requests.sql', 'utf8');
const subscriptions = readFileSync('supabase/subscriptions.sql', 'utf8');
const onboarding = readFileSync('supabase/migrations/20261230235900_require_platform_review_for_new_organizations.sql', 'utf8');
const admin = readFileSync('admin.html', 'utf8');
const customer = readFileSync('customer.html', 'utf8');

assert.match(migration, /create table if not exists public\.company_app_provisioning_requests/i);
assert.match(migration, /requested_mode text not null check \(requested_mode in \('license_purchase','subscription_rental'\)\)/i);
assert.match(migration, /status text not null default 'pending'[\s\S]*?'under_review'[\s\S]*?'provisioning'[\s\S]*?'active'/i);
assert.match(migration, /requester_user_id = \(select auth\.uid\(\)\)[\s\S]*?private\.is_platform_admin\(\)/i);
assert.match(migration, /private\.has_org_role\(p_organization_id, array\['owner','admin'\]\)/i);
assert.match(migration, /security definer[\s\S]*?set search_path = ''/i);
assert.match(migration, /if \(select auth\.uid\(\)\) is null or not private\.is_platform_admin\(\) then/i);
assert.match(migration, /for update[\s\S]*?Invalid application request state transition/i);
assert.match(migration, /insert into public\.platform_admin_audit_log/i);
assert.match(migration, /revoke all on public\.company_app_provisioning_requests from public, anon, authenticated/i);
assert.match(migration, /grant select on public\.company_app_provisioning_requests to authenticated/i);
assert.match(migration, /No client UPDATE\/DELETE policy or direct table write grants/i);
assert.match(migration, /does not create a deployment[\s\S]*?payment/i);
assert.match(subscriptions, /create table if not exists public\.subscriptions/i);
assert.match(subscriptions, /create table if not exists public\.subscription_payments/i);
assert.match(onboarding, /is_listed, is_verified/i);

assert.match(admin, /data-page="appRequests"/);
assert.match(admin, /admin_review_company_app_provisioning_request/);
assert.match(admin, /loadCompanyAppRequests/);
assert.ok(admin.includes("const buttons=$('[data-app-request-id=\"'+id+'\"]');"), 'review action disables every matching button');
assert.match(customer, /id="companyAppRequestForm"/);
assert.match(customer, /submit_company_app_provisioning_request/);
assert.match(customer, /loadCustomerCompanyAppRequests/);
console.log('Company app requests are separate, tenant-scoped, owner-reviewed, audited, and exposed through customer and admin workspaces without activating billing or deployments.');
