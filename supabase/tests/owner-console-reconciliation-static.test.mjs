/* Re-run reconciliation CI after the documentation-only checkpoint. */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

const html = readFileSync('commercial-admin.html', 'utf8');
const js = readFileSync('commercial-owner.js', 'utf8');
const deploy = readFileSync('.github/workflows/deploy-pages.yml', 'utf8');

const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]);
assert.equal(ids.length, new Set(ids).size, 'HTML contains duplicate IDs');

const idSet = new Set(ids);
const refs = [...js.matchAll(/\$\('([^']+)'\)/g)].map((m) => m[1]);
const missing = [...new Set(refs.filter((id) => !idSet.has(id)))];
assert.deepEqual(missing, [], 'JavaScript references missing HTML IDs');

const syntax = spawnSync(process.execPath, ['--check', 'commercial-owner.js'], { encoding: 'utf8' });
assert.equal(syntax.status, 0, syntax.stderr || syntax.stdout || 'JavaScript syntax check failed');

const rpcNames = [...new Set([...js.matchAll(/\.rpc\('([^']+)'/g)].map((m) => m[1]))];
assert.equal(rpcNames.length, 23, 'Unexpected owner RPC surface; review before changing this contract');

assert.match(html, /commercial-owner\.js\?v=3/, 'Owner console script cache version was not bumped');
assert.match(deploy, /branches: \[main\]/, 'Root Pages deployment must remain main-only');
assert.match(deploy, /release\/maaref-launch-2026-12-19/, 'Commercial release preview checkout was lost');
assert.match(deploy, /rm -f _site\/CNAME/, 'Unapproved custom domain must stay out of Pages artifact');

console.log(JSON.stringify({
  htmlIds: ids.length,
  javascriptElementReferences: refs.length,
  missingIds: missing.length,
  ownerRpcNames: rpcNames.length,
  javascriptSyntax: 'passed',
  rootDeployment: 'main-only',
  commercialReleasePreview: 'preserved',
  customDomainCname: 'removed from artifact'
}, null, 2));
