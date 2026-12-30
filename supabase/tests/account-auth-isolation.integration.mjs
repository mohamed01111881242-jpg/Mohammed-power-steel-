import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

const apiUrl = (process.env.API_URL || process.env.SUPABASE_URL || '').replace(/\/$/, '');
const anonKey = process.env.ANON_KEY || process.env.SUPABASE_ANON_KEY;
const serviceKey = process.env.SERVICE_ROLE_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY;
assert.ok(apiUrl && anonKey && serviceKey, 'local Supabase API_URL, ANON_KEY, and SERVICE_ROLE_KEY are required');

const runTag = `ci-${process.env.GITHUB_RUN_ID || Date.now()}-${randomUUID().slice(0, 8)}`;
const password = `Maaref-CI-${crypto.randomUUID()}-aA1!`;

async function call(path, { method = 'GET', key = anonKey, token = key, body, prefer } = {}) {
  const headers = { apikey: key, Authorization: `Bearer ${token}` };
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (prefer) headers.Prefer = prefer;
  const response = await fetch(`${apiUrl}${path}`, {
    method, headers, body: body === undefined ? undefined : JSON.stringify(body),
  });
  const raw = await response.text();
  let data = raw;
  try { data = raw ? JSON.parse(raw) : null; } catch {}
  return { ok: response.ok, status: response.status, data, raw };
}

function mustOk(result, label) {
  assert.ok(result.ok, `${label} failed (HTTP ${result.status}): ${JSON.stringify(result.data)}`);
  return result.data;
}

async function createAuthUser(email, metadata = {}) {
  const result = await call('/auth/v1/admin/users', {
    method: 'POST', key: serviceKey, token: serviceKey,
    body: { email, password, email_confirm: true, user_metadata: metadata },
  });
  return result;
}

async function login(email) {
  const result = mustOk(await call('/auth/v1/token?grant_type=password', {
    method: 'POST', body: { email, password },
  }), `password login for ${email}`);
  assert.ok(result.access_token, 'login must return an access token');
  return result.access_token;
}

async function rpc(token, name, args) {
  return mustOk(await call(`/rest/v1/rpc/${name}`, { method: 'POST', token, body: args }), name);
}

async function createOrganization(token, name, accountType) {
  const id = await rpc(token, 'create_organization_with_owner', {
    p_name: name, p_account_type: accountType, p_city: 'القاهرة',
  });
  assert.match(String(id), /^[0-9a-f-]{36}$/i, `organization RPC must return a UUID, got ${JSON.stringify(id)}`);
  return String(id);
}

async function visibleMemberships(token, organizationId) {
  const query = new URLSearchParams({
    select: 'organization_id,user_id,member_role',
    organization_id: `eq.${organizationId}`,
  });
  return mustOk(await call(`/rest/v1/memberships?${query}`, { token }), 'tenant-scoped membership read');
}

// Three independent identities are created only in the disposable local Auth service.
for (const role of ['customer', 'providerA', 'providerB']) {
  mustOk(await createAuthUser(`${runTag}-${role}@example.com`), `create ${role} auth user`);
}
const customerEmail = `${runTag}-customer@example.com`;
const providerAEmail = `${runTag}-providerA@example.com`;
const providerBEmail = `${runTag}-providerB@example.com`;
const customerToken = await login(customerEmail);
const providerAToken = await login(providerAEmail);
const providerBToken = await login(providerBEmail);

const customerOrg = await createOrganization(customerToken, `${runTag} customer`, 'customer');
const companyA = await createOrganization(providerAToken, `${runTag} delivery A`, 'delivery_company');
const companyB = await createOrganization(providerBToken, `${runTag} delivery B`, 'delivery_company');

// A user in company A must not enumerate memberships in company B, and vice versa.
assert.deepEqual(await visibleMemberships(providerAToken, companyB), [], 'company A must not read company B memberships');
assert.deepEqual(await visibleMemberships(providerBToken, companyA), [], 'company B must not read company A memberships');
assert.deepEqual(await visibleMemberships(customerToken, companyA), [], 'customer must not read a delivery company membership');
assert.deepEqual(await visibleMemberships(customerToken, customerOrg).then(rows => rows.map(x => x.member_role)), ['owner'],
  'customer must see only its own customer organization membership');

// Exercise the atomic restaurant checkout through the real PostgREST/Auth path on this full disposable schema.
const restaurantEmail = `${runTag}-restaurant@example.com`;
mustOk(await createAuthUser(restaurantEmail), 'create restaurant owner Auth user');
const restaurantToken = await login(restaurantEmail);
const restaurantOrg = await createOrganization(restaurantToken, `${runTag} restaurant`, 'restaurant');
const menuRows = mustOk(await call('/rest/v1/restaurant_menu_items?select=id', {
  method: 'POST', token: restaurantToken, prefer: 'return=representation',
  body: {
    organization_id: restaurantOrg,
    name: 'CI atomic meal',
    description: 'Disposable checkout integration item',
    category: 'CI',
    price_egp: 40,
    is_available: true,
    price_options: [{ name: 'Regular', price: 50 }],
    addons: [{ name: 'Tahina', price: 5 }, { name: 'Pickle', price: 3 }],
  },
}), 'create restaurant menu item');
assert.equal(menuRows.length, 1, 'restaurant owner must create one menu item');
const menuItemId = menuRows[0].id;
const checkoutArgs = {
  p_idempotency_key: randomUUID(),
  p_customer_organization_id: customerOrg,
  p_restaurant_organization_id: restaurantOrg,
  p_contact_name: 'CI Customer',
  p_contact_phone: '01012345678',
  p_dropoff_address: '12 Test Street, Building 4',
  p_dropoff_latitude: 30.1,
  p_dropoff_longitude: 31.2,
  p_dropoff_city: 'القاهرة',
  // Forged client-side prices are deliberately zero; only the server catalog may set the total.
  p_items: [{ menu_item_id: menuItemId, quantity: 2, variant_name: 'Regular',
    price: 0, unit_price_egp: 0, line_total: 0, addons: ['Tahina', 'Pickle'] }],
  p_order_note: 'Full-schema authenticated checkout integration test',
};
const orderId = await rpc(customerToken, 'create_food_order_atomic_v2', checkoutArgs);
assert.match(String(orderId), /^[0-9a-f-]{36}$/i, 'atomic checkout must return a committed order UUID');
const retryOrderId = await rpc(customerToken, 'create_food_order_atomic_v2', checkoutArgs);
assert.equal(retryOrderId, orderId, 'same idempotency key and payload must return the original order');

const mismatchedRetry = await call('/rest/v1/rpc/create_food_order_atomic_v2', {
  method: 'POST', token: customerToken,
  body: { ...checkoutArgs, p_items: [{ ...checkoutArgs.p_items[0], quantity: 3 }] },
});
assert.equal(mismatchedRetry.ok, false, 'same idempotency key with a changed payload must be rejected');
assert.match(String(mismatchedRetry.data?.message || mismatchedRetry.raw),
  /different order payload/i, 'changed-payload retry must return the idempotency mismatch reason');

// Negative catalog regressions: malformed prices and duplicate option/add-on names must fail closed.
async function patchMenuCatalog(patch, label) {
  mustOk(await call(`/rest/v1/restaurant_menu_items?id=eq.${menuItemId}`, {
    method: 'PATCH', token: restaurantToken, prefer: 'return=minimal', body: patch,
  }), label);
}
async function expectCatalogRejected(label, variantName = 'Regular', addons = ['Tahina']) {
  const args = { ...checkoutArgs, p_idempotency_key: randomUUID(),
    p_items: [{ menu_item_id: menuItemId, quantity: 1, variant_name: variantName, addons }] };
  const result = await call('/rest/v1/rpc/create_food_order_atomic_v2', {
    method: 'POST', token: customerToken, body: args,
  });
  assert.equal(result.ok, false, `${label}: malformed catalog entry must be rejected`);
}
await patchMenuCatalog({ price_options: [{ name: 'Regular', price: 'not-a-number' }] }, 'set malformed option price');
await expectCatalogRejected('malformed option price');
await patchMenuCatalog({ price_options: [{ name: 'Regular', price: 50 }, { name: 'Regular', price: 55 }] }, 'set duplicate option names');
await expectCatalogRejected('duplicate option names');
await patchMenuCatalog({ price_options: [{ name: 'Regular', price: 50 }], addons: [{ name: 'Tahina', price: 'bad-price' }] }, 'set malformed add-on price');
await expectCatalogRejected('malformed add-on price');
await patchMenuCatalog({ addons: [{ name: 'Tahina', price: 5 }, { name: 'Tahina', price: 7 }] }, 'set duplicate add-on names');
await expectCatalogRejected('duplicate add-on names');

const parentRows = mustOk(await call(
  `/rest/v1/service_requests?select=id,request_type,organization_id,created_by,targeted_provider_organization_id&id=eq.${orderId}`,
  { key: serviceKey, token: serviceKey },
), 'read atomic food-order parent as disposable service role');
assert.equal(parentRows.length, 1, 'atomic checkout must create exactly one parent food order');
assert.equal(parentRows[0].request_type, 'food_order');
assert.equal(parentRows[0].organization_id, customerOrg);
assert.equal(parentRows[0].targeted_provider_organization_id, restaurantOrg);

const itemRows = mustOk(await call(
  `/rest/v1/restaurant_order_items?select=menu_item_id,item_name,variant_name,quantity,unit_price_egp,addons,extras_total_egp,line_total_egp&request_id=eq.${orderId}`,
  { key: serviceKey, token: serviceKey },
), 'read atomic order item snapshot');
assert.equal(itemRows.length, 1, 'atomic checkout must create exactly one item snapshot');
assert.equal(Number(itemRows[0].unit_price_egp), 50, 'server must ignore forged client price and use catalog variant');
assert.equal(Number(itemRows[0].extras_total_egp), 8, 'server must calculate add-ons from the catalog');
assert.equal(Number(itemRows[0].line_total_egp), 116, 'server must calculate (50 + 5 + 3) × 2 = 116');
assert.deepEqual(itemRows[0].addons, [{ name: 'Tahina', price: 5 }, { name: 'Pickle', price: 3 }]);

const handoffRows = mustOk(await call(
  `/rest/v1/delivery_handoff_details?select=request_id,dropoff_city,dropoff_latitude,dropoff_longitude&request_id=eq.${orderId}`,
  { key: serviceKey, token: serviceKey },
), 'read committed delivery handoff');
assert.equal(handoffRows.length, 1, 'atomic checkout must commit exactly one handoff row');
assert.equal(handoffRows[0].dropoff_city, 'القاهرة');
assert.equal(Number(handoffRows[0].dropoff_latitude), 30.1);
assert.equal(Number(handoffRows[0].dropoff_longitude), 31.2);

const prematureDelivery = mustOk(await call(
  `/rest/v1/service_requests?select=id&parent_request_id=eq.${orderId}&request_type=eq.delivery`,
  { key: serviceKey, token: serviceKey },
), 'verify no delivery child is created before restaurant-ready');
assert.deepEqual(prematureDelivery, [], 'delivery child must wait for the restaurant-ready lifecycle');

console.log('PASS: authenticated full-schema atomic checkout creates one parent, item snapshot, and private handoff.');
console.log('PASS: catalog pricing/add-ons are authoritative; forged client prices are ignored.');
console.log('PASS: idempotent retry returns the same order; changed payload with same key is rejected.');
console.log('PASS: no delivery child is created before the restaurant-ready lifecycle.');

// Company owner creates a one-time invite. Auth trigger must bind the new courier to that company as staff.
const inviteCode = await rpc(providerAToken, 'create_courier_registration_code', {
  p_source: 'company', p_organization_id: companyA,
});
assert.match(String(inviteCode), /^MRF-[A-F0-9]{20}$/, 'company invite must use the expected one-time code format');

const invalidInvite = await createAuthUser(`${runTag}-invalid-courier@example.com`, {
  account_type: 'courier', courier_invite_code: 'MRF-INVALID-CODE', phone: '01000000000',
});
assert.equal(invalidInvite.ok, false, 'invalid courier invitation must be rejected by the Auth trigger');

mustOk(await createAuthUser(`${runTag}-courier@example.com`, {
  account_type: 'courier', courier_invite_code: inviteCode, phone: '01000000000',
}), 'create courier with valid company invite');
const courierEmail = `${runTag}-courier@example.com`;
const courierToken = await login(courierEmail);
const courierMemberships = await rpc(courierToken, 'list_my_delivery_company_memberships', {});
assert.ok(Array.isArray(courierMemberships), 'courier membership RPC must return an array');
assert.ok(courierMemberships.some(row =>
  row.organization_id === companyA && row.member_role === 'staff'
), 'courier must join the invited company as staff');
assert.deepEqual(await visibleMemberships(courierToken, companyB), [],
  'courier must not read a different delivery company membership');

// A consumed invitation must not create a second account or a second membership.
const reusedInvite = await createAuthUser(`${runTag}-reused-courier@example.com`, {
  account_type: 'courier', courier_invite_code: inviteCode, phone: '01000000001',
});
assert.equal(reusedInvite.ok, false, 'a consumed courier invitation must be rejected on reuse');

console.log('PASS: isolated Auth signup/login for customer, provider A, provider B, and courier.');
console.log('PASS: organization membership is isolated across unrelated tenants.');
console.log('PASS: company invite creates only a staff courier membership.');
console.log('PASS: invalid and reused courier invitation codes are rejected.');
