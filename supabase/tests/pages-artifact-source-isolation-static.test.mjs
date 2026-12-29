import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const provider = readFileSync('provider.html', 'utf8');
assert.match(provider, /const activeOfferSubmissionKeys\s*=\s*new Set\(\)/);
const match = provider.match(/async function runCreateOfferGuarded\(requestId,triggerButton\)\s*\{([\s\S]*?)\n\}\s*async function createOffer\(requestId\)/);
assert.ok(match, 'The duplicate-submission guard must wrap the current offer workflow.');
const guard = match[1];
assert.match(guard, /const lockKey=orgId\+': '\+requestId|const lockKey=orgId\+':'\+requestId/);
assert.match(guard, /activeOfferSubmissionKeys\.has\(lockKey\)/);
assert.match(guard, /activeOfferSubmissionKeys\.add\(lockKey\)/);
assert.match(guard, /button\.disabled=true/);
assert.match(guard, /finally\{[\s\S]*activeOfferSubmissionKeys\.delete\(lockKey\)/);
assert.match(guard, /button\.disabled=false/);
assert.match(provider, /if\(offer\)runCreateOfferGuarded\(offer\.dataset\.createOffer,offer\)/);
assert.match(provider, /await runCreateOfferGuarded\(requestId,companyDeliveryOffer\)/);
console.log('Provider offer duplicate-submission guard verified.');
