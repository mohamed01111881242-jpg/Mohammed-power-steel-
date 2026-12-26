import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const provider = readFileSync('provider.html', 'utf8');
assert.match(provider, /const activeOfferSubmissionKeys\s*=\s*new Set\(\)/);

const match = provider.match(/async function createOffer\(requestId\)\s*\{([\s\S]*?)\n\}\s*async function createOfferWorkflow/);
assert.ok(match, 'The provider offer submission guard must remain a separate workflow.');
const guard = match[1];

assert.match(guard, /const lockKey\s*=\s*orgId\s*\+\s*':'\s*\+\s*requestId/);
assert.match(guard, /if\s*\(activeOfferSubmissionKeys\.has\(lockKey\)\)\s*return/);
assert.match(guard, /activeOfferSubmissionKeys\.add\(lockKey\)/);
assert.match(guard, /button\.disabled\s*=\s*true/, 'All matching offer buttons must be disabled during submission.');
assert.match(guard, /finally\s*\{[\s\S]*activeOfferSubmissionKeys\.delete\(lockKey\)/, 'The submission lock must always be released.');
assert.match(guard, /if\s*\(button\.isConnected\)[\s\S]*button\.disabled\s*=\s*false/, 'Connected buttons must be restored after success, cancellation, or failure.');

console.log('Provider offer duplicate-submission guard verified.');
