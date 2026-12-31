import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const customer = readFileSync('customer.html', 'utf8');
const courier = readFileSync('courier.html', 'utf8');
const theme = readFileSync('maaref-takata-experience.css', 'utf8');

assert.match(customer, /maaref-takata-experience\.css\?v=1/, 'customer app must load the shared experience layer');
assert.match(courier, /maaref-takata-experience\.css\?v=1/, 'courier app must load the shared experience layer');
assert.match(theme, /--mrf-accent:#ff5a00/, 'shared accent must use Maaref orange');
assert.match(theme, /--mrf-charcoal:#313131/, 'shared dark surface must use charcoal');
assert.match(theme, /\.courier-command\{[\s\S]*?linear-gradient\(125deg,#313131/, 'courier command hub must use the unified palette');
assert.match(theme, /#courierMobileNav/, 'courier mobile navigation must receive the shared visual treatment');
assert.match(theme, /prefers-reduced-motion:reduce/, 'motion must respect reduced-motion accessibility');
assert.match(customer, /id="marketPromotions"/, 'customer marketplace promotions section must remain present');
assert.match(customer, /id="restaurantCatalog"/, 'customer restaurant catalog section must remain present');
assert.match(courier, /maaref-courier-mobile-bottom-navigation-v1/, 'courier mobile navigation styling and dock script must remain present');
assert.match(courier, /id="courierOperations"/, 'courier operational workspace must remain present');
assert.match(courier, /courier-sos-button/, 'courier SOS action styling and control must remain present');
assert.doesNotMatch(customer, /maaref-temp-courier\.js/, 'temporary courier must not load in customer app');
console.log('Maaref customer/courier experience checks passed.');
