import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Script } from 'node:vm';
const page=readFileSync('marsool-support.html','utf8');
for(const token of ['get_my_platform_staff_access','support.manage','marsool_support_preview_partner_settlement','marsool_support_approve_partner_payable','marsool_support_get_partner_payable_status','cash_paid','confirm(','لا يوجد تحويل نقدي منفذ','غير مدفوع'])
 assert.ok(page.includes(token),'Missing support UI guard: '+token);
assert.ok(page.includes('!lastPreview?.eligible_for_settlement_review'));
console.log('Marsool support payable UI and read-only status guards passed.');

for(const token of ['commissionPanel','commissionRate','marsool_admin_create_commission_policy','marsool_admin_activate_commission_policy','marsool_admin_get_commission_policies','تُحفظ نسخة السياسة ونسبتها ومبلغ العمولة وصافي المندوب'])
 assert.ok(page.includes(token),'Missing owner commission control: '+token);
const scripts=[...page.matchAll(/<script>([\s\S]*?)<\/script>/g)];
assert.ok(scripts.length>0,'Missing inline application script');
new Script(scripts.at(-1)[1]);
console.log('Marsool support commission controls and inline JavaScript syntax passed.');

for(const token of ['freelanceSettlementPanel','freelanceSettlementRequestId','marsool_support_preview_freelance_settlement','marsool_support_approve_freelance_payable','لا يثبت تحصيل النقد','لن يتم دفع نقد أو تحصيله','اعتماد القيدين المحاسبيين'])
 assert.ok(page.includes(token),'Missing verified freelance settlement control: '+token);
assert.ok(page.includes('!lastFreelanceSettlement?.eligible_for_approval'));
new Script(scripts.at(-1)[1]);
console.log('Verified freelance settlement preview/approval controls and inline JavaScript syntax passed.');

for(const token of ['freelancePayoutPanel','marsool_support_get_freelance_payout_queue','marsool_support_update_freelance_payout','مرجع التحويل الحقيقي','لا يوجد تكامل تحويل آلي مفعل'])
 assert.ok(page.includes(token),'Missing manual wallet/InstaPay payout control: '+token);
new Script(scripts.at(-1)[1]);
console.log('Manual wallet and InstaPay payout queue controls and JavaScript syntax passed.');
