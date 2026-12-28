import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('restaurant.html', 'utf8');
const panelStart = html.indexOf('id="courierPaymentPanel"');
const panelEnd = html.indexOf('id="orderFilters"', panelStart);
assert.ok(panelStart >= 0 && panelEnd > panelStart, 'restaurant payment confirmation panel must be inside the orders page');
const panel = html.slice(panelStart, panelEnd);
assert.match(panel, /تأكيد مدفوعات المندوبين/);
assert.match(panel, /لا تخصم مديونية العهدة بمجرد طلب المندوب/);
assert.match(panel, /لا تظهر هنا بيانات العميل أو عنوانه/);

const loaderStart = html.indexOf('async function loadCourierPayments()');
const reviewStart = html.indexOf('async function reviewCourierPayment(', loaderStart);
const metricsStart = html.indexOf('async function loadMetrics()', reviewStart);
assert.ok(loaderStart >= 0 && reviewStart > loaderStart && metricsStart > reviewStart,
  'payment inbox loader and review action must be defined before dashboard metrics');
const loader = html.slice(loaderStart, reviewStart);
const review = html.slice(reviewStart, metricsStart);

assert.match(loader, /db\.rpc\('get_restaurant_pending_courier_payments'/,
  'payment inbox must use the organization-scoped server RPC');
assert.match(loader, /current\.member_role/);
assert.match(loader, /'cashier'/, 'authorized restaurant cashiers must be able to review payment requests');
assert.match(loader, /current\.member_role/,
  'payment inbox must check the current restaurant membership role');
assert.match(loader, /data-payment-confirm/);
assert.match(loader, /data-payment-reject/);
assert.doesNotMatch(loader, /contact_phone|dropoff_address|dropoff_latitude|dropoff_longitude/,
  'restaurant inbox must not render customer handoff details');

assert.match(review, /db\.rpc\('review_restaurant_courier_payment'/,
  'restaurant decision must be submitted through the confirmation RPC');
assert.match(review, /p_decision:decision/);
assert.match(review, /هل استلم المطعم المبلغ الموضح بالكامل/,
  'confirmation must require an explicit human confirmation');
assert.match(review, /سبب رفض تأكيد استلام المبلغ/,
  'rejection must collect a reason');
assert.match(review, /await loadCourierPayments\(\)/,
  'payment inbox must refresh after a decision');

assert.match(html, /setInterval\(\(\)=>\{if\(user&&current&&document\.visibilityState==='visible'&&navigator\.onLine\)\{loadOrders\(\);loadCourierPayments\(\);\}\},10000\)/,
  'pending restaurant payments must refresh while the restaurant page is active');

console.log('Restaurant courier payment confirmation UI static checks passed.');
