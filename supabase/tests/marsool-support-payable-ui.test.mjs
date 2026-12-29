import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const page=readFileSync('marsool-support.html','utf8');
for(const token of ['get_my_platform_staff_access','support.manage','marsool_support_preview_partner_settlement','marsool_support_approve_partner_payable','marsool_support_get_partner_payable_status','cash_paid','confirm(','لا يوجد تحويل نقدي منفذ','غير مدفوع'])
 assert.ok(page.includes(token),'Missing support UI guard: '+token);
assert.ok(page.includes('!lastPreview?.eligible_for_settlement_review'));
console.log('Marsool support payable UI and read-only status guards passed.');
