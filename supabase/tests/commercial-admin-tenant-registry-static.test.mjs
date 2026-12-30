import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('commercial-admin.html','utf8');
const js = readFileSync('commercial-owner.js','utf8');
const admin = readFileSync('admin.html','utf8');

assert.match(js,/commercial_owner_admin_directory/,
  'commercial owner page reads the verified owner-only tenant directory RPC');
assert.match(js,/directoryData\.direct_companies/,
  'direct company registry is rendered from the directory result');
assert.match(js,/directoryData\.reseller_companies/,
  'reseller company registry is rendered from the directory result');
assert.match(js,/l\.license_status[\s\S]*?l\.purchased_price[\s\S]*?l\.collection_mode_snapshot/,
  'each company shows license state, immutable purchased price, and collection snapshot');
assert.match(html,/id="directCompanyList"/,
  'commercial admin page contains the direct company registry');
assert.match(html,/id="resellerCompanyList"/,
  'commercial admin page contains the reseller company registry');
assert.match(admin,/href="\.\/commercial-admin\.html"/,
  'main platform admin links to the commercial administration workspace');

assert.match(html,/id="directTenantForm"/,
  'owner commercial workspace exposes controlled direct-company registration');
assert.match(js,/commercial_owner_create_direct_tenant_for_email/,
  'direct company registration uses the owner-only backend RPC');
assert.match(js,/commercial_owner_set_tenant_status/,
  'tenant activation and suspension use the owner-only backend RPC');
assert.match(js,/syncInitialLicenseStatus[\s\S]*?option\.disabled=!canGoLive/, 'the UI prevents selecting trial or active license for a pending company');
assert.match(js,/commercial_owner_issue_license/,
  'license issuance uses the owner-only backend RPC');
assert.match(js,/commercial_owner_update_license/,
  'license lifecycle updates use the owner-only backend RPC');
const licenseGuard = readFileSync('supabase/migrations/20261230235980_require_active_tenant_for_live_license.sql','utf8');
assert.match(licenseGuard,/v_tenant_status is distinct from 'active'[\s\S]*?p_status in \('trialing','active'\)/,
  'database refuses trial or active licenses before tenant activation');
console.log('Commercial tenant registry wiring checks passed.');
