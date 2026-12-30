import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('restaurant.html', 'utf8');

// The restaurant-facing kitchen board must expose the complete forward-only
// preparation lifecycle and render actionable controls for each next stage.
for (const token of [
  "confirmed:'بانتظار بدء التجهيز'",
  "preparing:'قيد التحضير'",
  "ready:'جاهز للاستلام'",
  "const next=x.order_status==='confirmed'?'preparing':x.order_status==='preparing'?'ready':null",
  'data-next=',
  'data-status=',
  'بدء التحضير',
  'تأكيد أن الطلب جاهز'
]) assert.ok(html.includes(token), 'restaurant kitchen UI missing ' + token);

// A transition must be organization-scoped, role-gated, and performed by the
// authoritative RPC; direct browser writes to the kitchen table are forbidden.
assert.match(html, /!\['owner','admin','manager'\]\.includes\(current\.member_role\)/,
  'kitchen transitions must require restaurant management role');
assert.match(html, /db\.rpc\('update_restaurant_order_stage',\{p_restaurant_organization_id:current\.organization_id,p_request_id:id,p_status:stage/,
  'kitchen transition must call the scoped stage RPC');
assert.doesNotMatch(html, /\.from\(['"]restaurant_order_operations['"]\)\.(?:insert|update|upsert|delete)/,
  'browser must not directly mutate restaurant_order_operations');

// Delivery dispatch starts only after the restaurant marks the order ready;
// failures remain visible and provide a manual retry path.
assert.match(html, /if\(stage==='ready'\)\{try\{await createRestaurantCourierTask\(id,null\)/,
  'courier task creation must follow the ready transition');
assert.match(html, /طلب مندوب الآن/,
  'restaurant must retain a manual courier-dispatch retry action');
assert.match(html, /لم يتم إنشاء مهمة المندوب/,
  'dispatch failure must not be silently swallowed');

console.log('restaurant kitchen confirmed → preparing → ready UI, scoped RPC authorization, and post-ready courier dispatch contract passed');
