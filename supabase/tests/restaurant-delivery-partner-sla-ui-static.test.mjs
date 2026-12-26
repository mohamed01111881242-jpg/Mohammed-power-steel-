import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('provider.html', 'utf8');
const migration = readFileSync('supabase/migrations/20261226010000_restaurant_delivery_partner_three_minute_sla.sql', 'utf8');
const start = html.indexOf("async function loadExternalPartnerRequests(companyIds)");
const listener = html.indexOf("$('#externalPartnerRequests')?.addEventListener", start);
const end = html.indexOf("function renderMaarefDeliveryMap", listener);
assert.ok(start >= 0 && listener > start && end > listener, 'partner SLA inbox loader and response listener must exist');
const inbox = html.slice(start, listener);
const actions = html.slice(listener, end);

assert.match(inbox, /db\\.rpc\\('list_external_delivery_partner_requests_sla'/,
  'partner inbox must use the SLA-aware RPC');
assert.match(inbox, /x\\.turn_started_at\\s*&&\\s*deadline/,
  'active turn must require a server-provided turn start and deadline');
assert.match(inbox, /x\\.turn_started_at\\s*\\?\\s*'1'\\s*:\\s*'0'/,
  'turn-start state must be carried to the countdown element');
assert.match(migration, /CASE WHEN d\\.turn_started_at IS NOT NULL AND d\\.response_deadline_at>now\\(\\)/,
  'address visibility must be gated by active server deadline in the SQL migration');

const countdownStart = inbox.indexOf('const updateCountdowns');
const countdownEnd = inbox.indexOf('updateCountdowns();', countdownStart);
assert.ok(countdownStart >= 0 && countdownEnd > countdownStart, 'countdown updater must exist');
const countdown = inbox.slice(countdownStart, countdownEnd);
assert.match(countdown, /el\\.dataset\\.turnStarted!=='1'/,
  'queued partners must remain unable to respond');
assert.match(countdown, /!Number\\.isFinite\\(deadline\\)[\\s\\S]*?b\\.disabled=true/,
  'missing or invalid deadlines must disable response controls');
assert.match(countdown, /remaining===0[\\s\\S]*?b\\.disabled=true/,
  'expired deadlines must disable response controls');
assert.match(inbox, /partnerSlaRefreshTimer=setInterval\\(\\(\\)=>\\{if\\(!partnerSlaLoading\\)/,
  'the inbox must refresh to advance queued partner turns');

assert.match(actions, /data\\?\\.state==='accepted'/,
  'acceptance message must depend on authoritative RPC state');
assert.match(actions, /data\\?\\.state==='expired'/,
  'expiry response must be handled explicitly');
assert.match(actions, /data\\?\\.state==='waiting_turn'/,
  'out-of-turn response must be handled explicitly');
assert.match(actions, /data\\?\\.state==='rejected'/,
  'rejection message must depend on authoritative RPC state');
assert.match(actions, /await loadDeliveryDispatch\\(\\)/,
  'the dispatch view must refresh after a response');

console.log('Restaurant delivery partner SLA UI static regression checks passed.');
