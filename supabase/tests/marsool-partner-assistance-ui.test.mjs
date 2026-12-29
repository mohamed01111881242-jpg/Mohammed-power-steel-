import fs from 'node:fs';
import assert from 'node:assert/strict';

const courier=fs.readFileSync('marsool-freelance.html','utf8');
const support=fs.readFileSync('marsool-support.html','utf8');
for(const token of [
 'marsool_request_partner_assistance',
 'طلب مساعدة شريك',
 'marsool_partner_get_my_assistance_invitations',
 'marsool_partner_get_compensation_offer',
 'marsool_partner_respond_compensation_offer',
 'marsool_partner_get_assistance_addresses',
 'marsool_partner_start_assistance',
 'marsool_partner_end_assistance',
 'أقبل التعويض والشروط',
 'عرض تفاصيل المهمة بعد موافقة العميل'
]){
 assert.ok(courier.includes(token),'Missing courier partner-assistance UI contract: '+token);
}
for(const token of [
 'marsool_support_get_partner_assistance_queue',
 'marsool_support_offer_partner',
 'marsool_support_set_partner_compensation_offer',
 'إرسال دعوة للشريك',
 'إرسال عرض التعويض المحدد',
 'لن يُحمّل العميل بالمبلغ إلا بعد موافقته الصريحة'
]){
 assert.ok(support.includes(token),'Missing support partner-assistance UI contract: '+token);
}
for(const html of [courier,support]){
 const start=html.lastIndexOf('<script>');
 const end=html.lastIndexOf('</script>');
 assert.ok(start>=0&&end>start,'Inline application script is missing');
 new Function(html.slice(start+8,end));
}
console.log('Primary courier, partner, support assistance UI contracts and inline JavaScript syntax passed.');
