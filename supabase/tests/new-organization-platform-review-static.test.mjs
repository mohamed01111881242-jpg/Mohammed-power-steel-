import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const registration = readFileSync('supabase/migrations/20261230235900_require_platform_review_for_new_organizations.sql', 'utf8');
const moderation = readFileSync('supabase/migrations/20261203010000_admin_organization_moderation_and_audit.sql', 'utf8');
const adminUi = readFileSync('admin.html', 'utf8');

assert.match(registration, /create or replace function public\.create_organization_with_owner/i);
assert.match(registration, /is_listed,\s*is_verified/i,
  'new organization registration must explicitly set both marketplace visibility and verification');
assert.match(registration, /coalesce\(p_service_areas, '\{\}'\),\s*false,\s*false\)/i,
  'new organizations must be hidden and unverified until platform review');
assert.match(registration, /revoke all on function public\.create_organization_with_owner\([\s\S]*?from public, anon/i,
  'organization registration RPC must not be executable by anonymous users');
assert.match(moderation, /if \(select auth\.uid\(\)\) is null or not private\.is_platform_admin\(\) then/i,
  'only platform admins may approve organization visibility and verification');
assert.match(moderation, /insert into public\.platform_admin_audit_log/i,
  'organization moderation decisions must be audited');
assert.match(adminUi, /admin_set_organization_moderation/i,
  'admin UI must use the audited moderation RPC');
assert.match(adminUi, /data-org-moderate/i,
  'admin UI must expose explicit organization review actions');

console.log('New organization registrations default to pending private review; owner-only audited moderation remains in place.');
