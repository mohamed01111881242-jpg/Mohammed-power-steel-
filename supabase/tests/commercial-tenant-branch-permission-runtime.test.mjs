import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";

const { API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL } = process.env;
for (const [key, value] of Object.entries({ API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL })) {
  assert.ok(value, `Missing ${key}; this test requires disposable local Supabase.`);
}
assert.match(API_URL, /^http:\/\/(localhost|127\.0\.0\.1):54321$/i, "Refusing a non-local Supabase API URL.");
assert.match(DB_URL, /^(postgres(ql)?:\/\/)(postgres|[^@]+)@?(127\.0\.0\.1|localhost):54322\//i,
  "Refusing a non-local database URL.");

async function api(path, { method = "GET", key = ANON_KEY, bearer = key, body } = {}) {
  return fetch(`${API_URL}${path}`, {
    method,
    headers: {
      apikey: key,
      Authorization: `Bearer ${bearer}`,
      ...(body === undefined ? {} : { "Content-Type": "application/json" }),
    },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

async function createUser() {
  const email = `branch-permission-${randomUUID()}@maaref.test`;
  const password = `Branch-${randomUUID()}-Q7!`;
  const created = await api("/auth/v1/admin/users", {
    method: "POST", key: SERVICE_ROLE_KEY, bearer: SERVICE_ROLE_KEY,
    body: { email, password, email_confirm: true },
  });
  const user = await created.json().catch(() => ({}));
  assert.equal(created.status, 200, `Could not create disposable test user: ${JSON.stringify(user)}`);
  const login = await api("/auth/v1/token?grant_type=password", {
    method: "POST", body: { email, password },
  });
  const session = await login.json().catch(() => ({}));
  assert.equal(login.status, 200, `Could not sign in disposable test user: ${JSON.stringify(session)}`);
  assert.ok(session.access_token, "No local access token was returned.");
  return { id: user.id, token: session.access_token };
}

function psql(sql) {
  const result = spawnSync("psql", [DB_URL, "-X", "-At", "-v", "ON_ERROR_STOP=1", "-c", sql], { encoding: "utf8" });
  if (result.status !== 0) throw new Error(result.stderr || result.stdout);
  return result.stdout.trim();
}

async function rpc(name, token, body) {
  const response = await api(`/rest/v1/rpc/${name}`, { method: "POST", bearer: token, body });
  const payload = await response.json().catch(() => ({}));
  return { status: response.status, payload };
}

let user;
const tenantId = randomUUID();
const missingBranchPermissionBrandId = randomUUID();
const suffix = randomUUID().slice(0, 8);

try {
  user = await createUser();
  psql(`
    insert into commercial.business_tenants
      (id,display_name,source_type,reseller_id,created_by,status)
    values ('${tenantId}'::uuid,'Branch Permission Fixture ${suffix}','direct',null,'${user.id}'::uuid,'active');

    insert into commercial.tenant_memberships
      (tenant_id,user_id,member_role,membership_status,invited_by,activated_at)
    values ('${tenantId}'::uuid,'${user.id}'::uuid,'owner','active','${user.id}'::uuid,now());

    insert into commercial.owner_access_policies
      (scope_type,scope_id,capability_key,is_allowed,updated_by)
    values ('tenant','${tenantId}'::uuid,'tenant.manage_restaurants',true,'${user.id}'::uuid);
  `);

  const createBody = {
    p_tenant_id: tenantId,
    p_brand_organization_id: missingBranchPermissionBrandId,
    p_name: "Unauthorized Branch",
    p_city: "Cairo",
    p_phone: null,
  };
  const dashboardBody = { p_tenant_id: tenantId, p_brand_organization_id: missingBranchPermissionBrandId };

  for (const [name, body] of [
    ["commercial_tenant_create_branch", createBody],
    ["commercial_tenant_branch_dashboard", dashboardBody],
  ]) {
    const result = await rpc(name, user.token, body);
    assert.equal(result.status, 403, `${name} must reject restaurant-only access: ${JSON.stringify(result.payload)}`);
    assert.equal(result.payload.code, "42501", `${name} returned the wrong denial code: ${JSON.stringify(result.payload)}`);
    assert.match(result.payload.message || "", /branch management/i,
      `${name} did not identify the missing branch-management permission: ${JSON.stringify(result.payload)}`);
    console.log(`PASS ${name}: restaurant permission alone cannot manage branches.`);
  }

  psql(`
    update commercial.owner_access_policies
    set is_allowed=false,updated_by='${user.id}'::uuid,updated_at=now()
    where scope_type='tenant' and scope_id='${tenantId}'::uuid and capability_key='tenant.manage_restaurants';
    insert into commercial.owner_access_policies
      (scope_type,scope_id,capability_key,is_allowed,updated_by)
    values ('tenant','${tenantId}'::uuid,'tenant.manage_branches',true,'${user.id}'::uuid)
    on conflict(scope_type,scope_id,capability_key) do update
      set is_allowed=true,updated_by=excluded.updated_by,updated_at=now();
  `);

  for (const [name, body] of [
    ["commercial_tenant_create_branch", createBody],
    ["commercial_tenant_branch_dashboard", dashboardBody],
  ]) {
    const result = await rpc(name, user.token, body);
    assert.equal(result.status, 403, `${name} must reject branch-only access without restaurant access: ${JSON.stringify(result.payload)}`);
    assert.equal(result.payload.code, "42501", `${name} returned the wrong denial code: ${JSON.stringify(result.payload)}`);
    assert.match(result.payload.message || "", /branch management/i,
      `${name} did not enforce the paired permission requirement: ${JSON.stringify(result.payload)}`);
    console.log(`PASS ${name}: branch permission alone cannot bypass restaurant access.`);
  }

  psql(`
    update commercial.owner_access_policies
    set is_allowed=true,updated_by='${user.id}'::uuid,updated_at=now()
    where scope_type='tenant' and scope_id='${tenantId}'::uuid
      and capability_key in ('tenant.manage_restaurants','tenant.manage_branches');
  `);

  for (const [name, body] of [
    ["commercial_tenant_create_branch", createBody],
    ["commercial_tenant_branch_dashboard", dashboardBody],
  ]) {
    const result = await rpc(name, user.token, body);
    assert.equal(result.status, 403, `${name} should continue to tenant/brand validation after both permissions are granted: ${JSON.stringify(result.payload)}`);
    assert.equal(result.payload.code, "42501", `${name} returned the wrong tenant-scope denial code: ${JSON.stringify(result.payload)}`);
    assert.match(result.payload.message || "", /brand restaurant is not linked/i,
      `${name} failed before reaching the tenant-scoped brand check: ${JSON.stringify(result.payload)}`);
    console.log(`PASS ${name}: both delegated permissions pass the authorization gate; tenant/brand isolation remains enforced.`);
  }

  assert.equal(psql(`select count(*) from commercial.tenant_branches where tenant_id='${tenantId}'::uuid;`), "0",
    "Permission-denial tests must not create branch records.");
  assert.equal(psql(`select count(*) from commercial.tenant_organization_links where tenant_id='${tenantId}'::uuid;`), "0",
    "Permission-denial tests must not create operating-unit links.");
  console.log("PASS restaurant branch permission matrix on disposable local Supabase.");
} finally {
  if (user?.id) {
    try {
      psql(`
        delete from commercial.owner_access_policies where scope_type='tenant' and scope_id='${tenantId}'::uuid;
        delete from commercial.tenant_memberships where tenant_id='${tenantId}'::uuid;
        delete from commercial.business_tenants where id='${tenantId}'::uuid;
      `);
    } catch (error) {
      process.stderr.write(`WARN disposable branch test row cleanup failed: ${error.message}\\n`);
    }
    const removed = await api(`/auth/v1/admin/users/${user.id}`, {
      method: "DELETE", key: SERVICE_ROLE_KEY, bearer: SERVICE_ROLE_KEY,
    });
    if (![200, 204].includes(removed.status)) {
      process.stderr.write(`WARN disposable branch test user cleanup failed: HTTP ${removed.status}\\n`);
    }
  }
}
