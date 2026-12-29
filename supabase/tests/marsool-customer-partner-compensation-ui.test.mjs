import fs from 'node:fs';
import assert from 'node:assert/strict';

const html=fs.readFileSync('marsool-customer.html','utf8');
for(const token of [
 'partnerCompensations',
 'marsool_customer_get_partner_compensation_inbox',
 'marsool_customer_respond_partner_compensation',
 'أوافق على التعويض',
 'أرفض التعويض',
 'التعويض على العميل',
 'p_offer_version',
 'p_idempotency_key',
 'customer-partner-consent-'
]){
 assert.ok(html.includes(token),'Missing customer partner-compensation consent UI contract: '+token);
}
assert.match(html,/data-partner-consent="approve"/);
assert.match(html,/data-partner-consent="decline"/);
const scriptStart=html.lastIndexOf('<script>');
const scriptEnd=html.lastIndexOf('</script>');
assert.ok(scriptStart>=0 && scriptEnd>scriptStart,'Customer page inline script is missing');
new Function(html.slice(scriptStart+8,scriptEnd));
console.log('Customer partner-compensation consent UI contract and inline JavaScript syntax passed.');
