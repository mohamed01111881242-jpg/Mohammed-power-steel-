import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const sql = readFileSync('supabase/proposals/platform-courier-remittance-dashboard-proposal.sql','utf8');
const courier = readFileSync('courier.html','utf8');

for (const field of [
  'pending_collection_egp',
  'verified_cash_collected_egp',
  'assessed_remittance_egp',
  'remitted_net_egp',
  'verified_remittance_due_egp',
  'collections_pending_review'
]) assert.ok(sql.includes(field), `missing dashboard field: ${field}`);

assert.match(sql,/where courier_user_id=v_user/i);
assert.match(sql,/where p\.courier_user_id=v_user/i);
assert.match(sql,/where receipt_id is null[\s\S]*?courier_user_id=v_user/i);
assert.ok(sql.includes('if v_user is null then') && sql.includes('Authentication required'));
assert.match(sql,/revoke all on function public\.get_my_platform_courier_remittance_dashboard\(\) from public,anon/i);
assert.match(sql,/grant execute on function public\.get_my_platform_courier_remittance_dashboard\(\) to authenticated/i);
assert.match(sql,/v_assessed-v_allocated\+v_receipt_reversed-v_obligation_reversed/i);
assert.ok(courier.includes('get_my_platform_courier_remittance_dashboard'));
assert.ok(courier.includes('verified_remittance_due_egp'));
assert.ok(courier.includes('remitted_net_egp'));
console.log('Platform courier remittance dashboard static contract passed.');
