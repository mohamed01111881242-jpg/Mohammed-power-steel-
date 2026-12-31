import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const read = (name) => fs.readFileSync(path.join(root, name), 'utf8');
const customer = read('customer.html');
const restaurant = read('restaurant.html');
const businessTools = read('business-tools.html');
const theme = read('maaref-theme.css');
const tempCourier = read('maaref-temp-courier.js');
const supportChat = read('maaref-chat.js');

assert.doesNotMatch(customer, /maaref-ai-widget\.js|maarefAiWidget|مساعد معارف/i,
  'The customer-facing page must not load or render the Maaref assistant.');
assert.doesNotMatch(customer, /maaref-temp-courier\.js|احجز مندوب مؤقت/i,
  'Temporary courier booking must not be exposed to customers.');
assert.match(customer, /maaref-chat\.js/,
  'The support inbox remains available independently of the assistant.');

assert.match(restaurant, /maaref-temp-courier\.js/,
  'The restaurant app must retain the temporary courier module.');
assert.match(businessTools, /maaref-temp-courier\.js/,
  'Restaurant business tools must retain the temporary courier module.');

const allowedTemporaryCourierPages = new Set(['restaurant.html', 'business-tools.html']);
for (const name of fs.readdirSync(root).filter((file) => file.endsWith('.html'))) {
  const source = read(name);
  if (allowedTemporaryCourierPages.has(name)) {
    assert.match(source, /maaref-temp-courier\.js/,
      `${name} is an approved restaurant surface and must retain the temporary courier module.`);
  } else {
    assert.doesNotMatch(source, /maaref-temp-courier\.js/,
      `Temporary courier module leaked into non-restaurant page: ${name}`);
  }
}

for (const [name, source] of [['customer.html', customer], ['restaurant.html', restaurant], ['business-tools.html', businessTools]]) {
  assert.match(source, /maaref-theme\.css/,
    `${name} must load the shared Maaref brand theme.`);
}
assert.match(theme, /--maaref-orange:\s*#FF5A00/i);
assert.match(theme, /--maaref-charcoal:\s*#313131/i);
assert.match(theme, /--maaref-page:\s*#F7F7F7/i);
assert.match(tempCourier, /#FF5A00/i);
assert.doesNotMatch(tempCourier, /#176b4b|#123d2e|#176345/i,
  'Temporary courier module must use the updated orange/charcoal palette.');
assert.doesNotMatch(supportChat, /#176b4b|#155c40/i,
  'Support inbox must use the updated orange palette.');

console.log('Maaref UI scope and brand regression checks passed.');
