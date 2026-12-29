import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';

const html = fs.readFileSync('marsool-freelance.html', 'utf8');
const home = fs.readFileSync('mobile-home.html', 'utf8');
const customer = fs.readFileSync('marsool-customer.html', 'utf8');
const support = fs.readFileSync('marsool-support.html', 'utf8');
assert.match(home, /href="marsool-freelance\.html"/, 'mobile home must link to the independent freelance portal');
assert.match(html, /marsool_register_courier/, 'freelance self-registration RPC must be wired');
assert.match(html, /marsool_get_courier_profile/, 'own profile RPC must be wired');
assert.match(html, /marsool_get_my_freelance_presence/, 'own presence state must be restored on reload');
assert.match(html, /marsool_set_presence/, 'presence RPC must be wired');
assert.match(html, /marsool_get_my_freelance_offers/, 'freelance offer inbox RPC must be wired');
assert.match(html, /marsool_get_my_freelance_active_delivery/, 'accepted courier must be able to read their assigned delivery');
assert.match(html, /activeDeliveryCard/, 'freelance portal must show the assigned delivery details after acceptance');
assert.match(html, /marsool_freelance_mark_picked_up/, 'assigned courier must be able to confirm pickup');
assert.match(html, /marsool_freelance_mark_in_transit/, 'assigned courier must be able to start transit');
assert.match(html, /marsool_freelance_confirm_delivery/, 'courier must confirm delivery with the customer-held code');
assert.match(html, /marsool_freelance_get_my_payables/, 'courier must read only their own approved payables');
assert.match(html, /payablesCard/, 'freelance portal must show approved unpaid payable accruals');
assert.match(html, /لا يعني أن المبلغ دُفع نقدًا/, 'courier payable UI must not imply cash payout');
assert.match(html, /marsool_freelance_request_payout/, 'courier must be able to request a payout');
assert.match(html, /marsool_freelance_get_my_payouts/, 'courier must see their own payout history');
assert.match(html, /InstaPay/, 'courier payout UI must offer InstaPay');
assert.match(html, /Vodafone Cash/, 'courier payout UI must offer Egyptian e-wallets');
assert.match(html, /لن يتم أي تحويل تلقائي/, 'courier UI must not imply automatic money transfer');
assert.match(html, /marsool_freelance_accept_offer/, 'acceptance RPC must be wired');
assert.match(html, /o\.quoted_fare==null\?'disabled'/, 'unpriced offers must not be accepted');
assert.match(html, /confirm\(/, 'courier acceptance must require explicit confirmation');
assert.match(html, /30000/, 'online heartbeat must refresh GPS every 30 seconds');
assert.match(html, /45 ثانية/, 'offer expiry must be explained to the courier');
assert.match(html, /لا توجد مفاوضة سعرية مفعّلة/, 'UI must not claim price negotiation is available');
assert.doesNotMatch(html, /service_role|SUPABASE_SERVICE_ROLE_KEY/i, 'service-role secrets must never be shipped to the browser');
assert.doesNotMatch(html, /platform_courier/, 'freelance portal must not reuse the direct restaurant courier lane');

const scripts = [...html.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script\s*>/gi)]
  .map(match => match[1]).filter(source => source.trim());
assert.ok(scripts.length, 'portal must contain its application script');
for (const [index, source] of scripts.entries()) {
  new vm.Script(source, { filename: `marsool-freelance-inline-${index}.js` });
}
assert.match(home, /href="marsool-customer\.html"/, 'mobile home must link to customer Marsool intake');
assert.match(customer, /supabase-js@2/, 'customer portal must load the Supabase browser client');
assert.match(customer, /marsool_customer_create_draft_request/, 'customer draft request RPC must be wired');
assert.match(customer, /marsool_customer_get_my_requests/, 'customer own-request read RPC must be wired');
assert.match(customer, /setInterval\(loadRequests,15000\)/, 'customer request statuses must refresh while the page is open');
assert.match(customer, /marsool_customer_confirm_quote/, 'customer must explicitly approve a quote before dispatch');
assert.match(customer, /marsool_customer_cancel_unassigned_request/, 'customer must be able to cancel unassigned requests');
assert.match(customer, /marsool_customer_get_my_delivery_tracking/, 'customer must retrieve courier location only for own accepted delivery');
assert.match(customer, /originCityCode/, 'customer may provide city code for a scoped pricing policy');
assert.match(customer, /destinationCityCode/, 'destination city code must be retained for journey-scope validation');
assert.match(customer, /data-track/, 'customer portal must expose tracking for assigned deliveries');
assert.match(customer, /marsool_customer_issue_delivery_code/, 'customer must issue their own delivery code');
assert.match(customer, /data-code/, 'customer portal must expose delivery-code issuance during transit');
assert.match(customer, /delivery-code-/, 'delivery code output must remain separate from live tracking updates');
assert.match(customer, /لا تعطِ الرمز للمندوب إلا بعد وصول الشحنة إليك واستلامها فعليًا/, 'customer must be warned to share the code only after physical receipt');
assert.match(customer, /هل توافق على الأجرة والمسافة المعروضتين/, 'quote confirmation must be explicit');
assert.match(customer, /لم يتم تحديد أجرة أو إرسال الطلب للمندوبين بعد/, 'customer must see draft-only and no-price disclosure');
assert.doesNotMatch(customer, /service_role|SUPABASE_SERVICE_ROLE_KEY/i, 'customer page must not ship service-role secrets');
const customerScripts = [...customer.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script\s*>/gi)]
  .map(match => match[1]).filter(source => source.trim());
for (const [index, source] of customerScripts.entries()) {
  new vm.Script(source, { filename: `marsool-customer-inline-${index}.js` });
}
assert.match(support, /marsool_support_get_pending_customer_requests/, 'support portal must load pending customer requests');
assert.match(support, /marsool_support_get_active_pricing_policies/, 'support portal must list active pricing policies');
assert.match(support, /marsool_support_quote_customer_request/, 'support portal must prepare a server-priced quote');
assert.match(support, /marsool_support_preview_freelance_settlement/, 'support must preview verified freelance settlement');
assert.match(support, /marsool_support_approve_freelance_payable/, 'support must approve courier payable and commission accrual');
assert.match(support, /تسوية طلبات المندوب الحر بعد رمز التسليم/, 'support must distinguish verified freelance settlement from partner assistance');
assert.match(support, /marsool_admin_create_pricing_policy/, 'owner portal must create versioned pricing policies');
assert.match(support, /marsool_admin_activate_pricing_policy/, 'owner portal must explicitly activate pricing policies');
assert.match(support, /data-activate-policy/, 'owner must be able to activate a previously saved policy version');
assert.match(support, /origin_latitude:coords\[0\]/, 'support quote must attach verified pickup coordinates');
assert.match(support, /destination_longitude:coords\[3\]/, 'support quote must attach verified dropoff coordinates');
assert.match(support, /route_distance_km:distance/, 'support quote must bind route evidence to the quoted distance');
const supportScripts = [...support.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script\s*>/gi)]
  .map(match => match[1]).filter(source => source.trim());
for (const [index, source] of supportScripts.entries()) {
  new vm.Script(source, { filename: `marsool-support-inline-${index}.js` });
}
console.log(`Marsool freelance, customer and support portals static checks passed; ${scripts.length + customerScripts.length + supportScripts.length} inline scripts parsed.`);
