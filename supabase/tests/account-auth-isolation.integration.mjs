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
