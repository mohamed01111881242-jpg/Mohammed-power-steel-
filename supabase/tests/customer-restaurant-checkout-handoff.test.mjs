import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const customer = readFileSync('customer.html', 'utf8');
const checkout = readFileSync('restaurant-checkout.html', 'utf8');

// The customer cart handoff must persist a complete, restaurant-scoped snapshot
// before navigating away from the marketplace.
const handlerStart = customer.indexOf("if(e.target.closest('#restaurantCheckoutButton'))");
assert.ok(handlerStart >= 0, 'restaurant checkout button must have a click handler');
const handlerEnd = customer.indexOf("\n }\n});", handlerStart);
assert.ok(handlerEnd > handlerStart, 'restaurant checkout handler must have a bounded event branch');
const handler = customer.slice(handlerStart, handlerEnd);
for (const token of [
  'restaurantCart.length',
  'restaurantCartRestaurantId',
  'restaurant.id',
  'restaurantName:restaurant.name',
  'items:restaurantCart',
  "sessionStorage.setItem('maaref_restaurant_checkout_cart'",
  "location.href='./restaurant-checkout.html'"
]) assert.ok(handler.includes(token), 'customer cart handoff must include ' + token);
assert.ok(handler.indexOf("sessionStorage.setItem('maaref_restaurant_checkout_cart'") < handler.indexOf("location.href='./restaurant-checkout.html'"),
  'cart snapshot must be saved before checkout navigation');

// Checkout must render the handed-off cart and remain fail-closed until release approval.
assert.match(checkout, /sessionStorage\.getItem\('maaref_restaurant_checkout_cart'\)/,
  'checkout must read the cart snapshot saved by the customer marketplace');
assert.match(checkout, /function renderCart\(\)[\s\S]*?cartState\?\.items[\s\S]*?cartTotal\(\)/,
  'checkout must render the saved items and calculate their total');
assert.match(checkout, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/,
  'atomic food-order release must remain disabled until production approval');
assert.match(checkout, /if\(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED\)[\s\S]*?لم يتم تنفيذ أي عملية حفظ/,
  'checkout submit must stop before any backend write while the release gate is false');
assert.match(checkout, /if\(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED\)\{\$\('confirmOrder'\)\.disabled=true/,
  'authenticated checkout must visibly disable confirmation while release is closed');

// The dormant release path must retain idempotency and preserve the cart on failure.
assert.match(checkout, /maaref_food_order_idempotency_key/,
  'atomic order attempts must use a persisted idempotency key');
assert.match(checkout, /create_food_order_atomic_v2/,
  'future order creation must use the single atomic RPC');
const finalized = checkout.indexOf('orderFinalized=true');
const clearCart = checkout.indexOf("sessionStorage.removeItem('maaref_restaurant_checkout_cart')");
assert.ok(finalized >= 0 && clearCart > finalized,
  'cart may only be cleared after the atomic RPC returns a created order');
assert.match(checkout, /بيانات السلة ما زالت محفوظة/,
  'failed order submission must tell the customer their cart is preserved');

console.log('customer restaurant cart handoff, checkout rendering, fail-closed release gate, and idempotent atomic submission contract passed');
