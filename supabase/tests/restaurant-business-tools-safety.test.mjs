import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('business-tools.html', 'utf8');

// Only authenticated memberships for the signed-in user may populate the workspace.
assert.match(html, /\.from\('memberships'\)[\s\S]*?\.eq\('user_id',user\.id\)/,
  'business tools must load only memberships belonging to the signed-in user');
assert.match(html, /function roleCanManage\(o\)\{return \['owner','admin','manager'\]\.includes\(o\.member_role\);\}/,
  'only owner, admin, and manager roles may mutate restaurant data');

// Every menu read and mutation must carry the active organization scope.
assert.match(html, /\.from\('restaurant_menu_items'\)\.select\('\*'\)\.eq\('organization_id',current\.organization_id\)/,
  'menu listing must be scoped to the selected organization');
assert.match(html, /organization_id:current\.organization_id,name:/,
  'new menu items must be written with the selected organization id');
assert.match(html, /\.update\(row\)\.eq\('id',id\)\.eq\('organization_id',current\.organization_id\)/,
  'menu updates must be constrained by both item id and organization id');
assert.match(html, /\.delete\(\)\.eq\('id',id\)\.eq\('organization_id',current\.organization_id\)/,
  'menu deletion must be constrained by both item id and organization id');

// Food-order selection and delivery creation must use organization-aware RPCs.
assert.match(html, /list_restaurant_ready_food_orders/);
assert.match(html, /p_restaurant_organization_id:current\.organization_id/);
assert.match(html, /create_restaurant_food_order_delivery_request/);
assert.match(html, /p_food_order_request_id:sourceFoodOrderId/);

// The browser must not directly rewrite food-order lifecycle tables.
// Order creation and lifecycle transitions remain backend-owned operations.
assert.doesNotMatch(html, /\.from\('service_requests'\)\.(?:insert|update|upsert|delete)/,
  'restaurant tools must not directly mutate service_requests');
assert.doesNotMatch(html, /\.from\('restaurant_order_items'\)\.(?:insert|update|upsert|delete)/,
  'restaurant tools must not directly mutate restaurant_order_items');

// Kitchen transitions belong to the dedicated restaurant operations page, not this
// business-tools page; this guard only verifies the latter's catalog and delivery scope.
assert.ok(!/data-(?:restaurant-)?(?:kitchen|food-order-state|preparation-state)/i.test(html),
  'restaurant kitchen state controls are not yet implemented in this page');

console.log('restaurant business-tools tenant scoping, role gates, menu mutation scope, and delivery RPC safeguards passed; kitchen transitions are handled in the separate restaurant operations workspace');
