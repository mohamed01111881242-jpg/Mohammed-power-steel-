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

console.log('Commercial tenant registry wiring checks passed.');
