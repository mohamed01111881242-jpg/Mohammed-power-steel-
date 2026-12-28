import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('courier.html', 'utf8');
const previewStart = html.indexOf('async function showRestaurantPaymentPreview(');
const submitStart = html.indexOf('async function submitRestaurantPaymentRequest(', previewStart);
const listenerStart = html.indexOf("document.addEventListener('click',async e=>{", submitStart);
const loadTasksStart = html.indexOf('async function loadTasks()', listenerStart);
assert.ok(previewStart >= 0 && submitStart > previewStart && listenerStart > submitStart && loadTasksStart > listenerStart,
  'courier preview, submit, and delegated handlers must exist before task loader');

const preview = html.slice(previewStart, submitStart);
const submit = html.slice(submitStart, listenerStart);
const loader = html.slice(loadTasksStart, html.indexOf('async function loadFreeCourierWallet()', loadTasksStart));

assert.match(loader, /db\.rpc\('can_request_restaurant_courier_payment'/,
  'only eligible assigned food deliveries should show the restaurant payment action');
assert.match(html, /id="courierThreeBalances"/,
  'courier wallet must display the three separate balances');
assert.match(loader, /db\.rpc\('get_my_courier_three_balance_summary'/,
  'courier wallet must read the server-calculated three-balance summary');
assert.match(loader, /مديونية العهدة/);
assert.match(loader, /مديونية التوريد/);
assert.match(loader, /المستحقات والأرباح/);
assert.match(loader, /data-open-restaurant-payment/,
  'eligible restaurant delivery must show the pay restaurant action');
assert.match(preview, /db\.rpc\('get_restaurant_courier_payment_preview'/,
  'first click must reveal the restaurant amount and item summary');
assert.match(preview, /المبلغ المطلوب دفعه للمطعم/);
assert.match(preview, /لا تظهر بيانات العميل في هذه المرحلة/);
assert.doesNotMatch(preview, /db\.rpc\('request_restaurant_courier_payment'/,
  'opening the preview must not submit the payment confirmation request');
assert.match(submit, /db\.rpc\('request_restaurant_courier_payment'/,
  'courier must explicitly submit after actually paying the restaurant');
assert.match(submit, /هل دفعت المبلغ المعروض للمطعم بالفعل/);
assert.match(submit, /crypto\.randomUUID\(\)/);
assert.match(submit, /لن تخصم مديونية العهدة إلا بعد تأكيد المطعم لاستلام المبلغ/);
assert.match(html, /data-submit-restaurant-payment/,
  'payment submission must be a separate second action');

console.log('Courier restaurant payment preview and request UI static checks passed.');
