import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const supervisor = readFileSync('supervisor.html', 'utf8');
const admin = readFileSync('admin.html', 'utf8');

// The permission request must be tied to the current auth/session generation.
assert.match(supervisor, /let [^;]*accessRequestId\s*=\s*0/);
assert.match(supervisor, /const requestId\s*=\s*\+\+accessRequestId/);
assert.ok((supervisor.match(/if\s*\(requestId\s*!==\s*accessRequestId\)\s*return/g) || []).length >= 2,
  'stale permission responses must be ignored after each asynchronous boundary');
assert.match(supervisor, /authData\?\.user\?\.id\s*!==\s*user\.id/,
  'the authenticated user must still match the user whose permissions were requested');
assert.match(supervisor, /validStatuses\s*=\s*\['pending','inactive','active','owner'\]/);
assert.match(supervisor, /!Array\.isArray\(data\.permissions\)/,
  'malformed permission responses must fail closed');

// Navigation is gated before following module links or invoking module loaders.
const openModuleAt = supervisor.indexOf('function openModule(id)');
const accessGateAt = supervisor.indexOf("const authorized=currentAccess?.status==='owner'", openModuleAt);
const hrefNavigationAt = supervisor.indexOf('if(m.href)', openModuleAt);
assert.ok(openModuleAt >= 0 && accessGateAt > openModuleAt && hrefNavigationAt > accessGateAt,
  'module authorization must run before navigation or module loading');
assert.match(supervisor, /currentAccess=null;showOnly\('authPanel'\)/,
  'failed session refresh must clear cached permissions and hide the supervisor panel');

// Audit history must show the real action and escaped entity/decision details.
assert.match(admin, /const action=String\(x\.action\|\|'admin_action'\)/);
assert.match(admin, /actionLabels\[action\]\|\|action/);
assert.match(admin, /entityLabels\[x\.entity_type\]/);
assert.match(admin, /esc\(x\.entity_id\)/);
assert.match(admin, /esc\(summary\)/);

console.log('Maaref supervisor authorization and admin audit static regression checks passed.');
