import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";

const apiUrl = process.env.API_URL;
const anonKey = process.env.ANON_KEY;
const serviceKey = process.env.SERVICE_ROLE_KEY;
const dbUrl = process.env.DB_URL;

for (const [name, value] of Object.entries({ API_URL: apiUrl, ANON_KEY: anonKey, SERVICE_ROLE_KEY: serviceKey, DB_URL: dbUrl })) {
  assert.ok(value, `Missing ${name}; run this only against the local Supabase stack.`);
}
assert.match(apiUrl, /^http:\/\/(localhost|127\.0\.0\.1):54321$/i, "Refusing a non-local Supabase API URL.");
assert.match(dbUrl, /^(postgres(ql)?:\/\/)(postgres|[^@]+)@?(127\.0\.0\.1|localhost):54322\//i,
  "Refusing a non-local database URL.");

const rpcContracts = {
  commercial_owner_dashboard: ["resellers", "products"],
  commercial_owner_admin_directory: ["direct_companies", "reseller_companies", "resellers", "products"],
  commercial_owner_access_targets: ["resellers", "tenants", "policies"],
  commercial_owner_financial_dashboard: ["invoices", "collection_reports", "settlements", "ledger"],
  commercial_owner_support_dashboard: ["staff", "cases"],
};

async function request(path, { method = "GET", key = anonKey, bearer = key, body } = {}) {
  return fetch(`${apiUrl}${path}`, {
    method,
    headers: {
      apikey: key,
      Authorization: `Bearer ${bearer}`,
      ...(body === undefined ? {} : { "Content-Type": "application/json" }),
    },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

async function createTestUser(label, suffix) {
  const email = `owner-read-${label}-${suffix}@maaref.test`;
  const password = `Isolated-${randomUUID()}-A9!`;
  const response = await request("/auth/v1/admin/users", {
    method: "POST",
    key: serviceKey,
    bearer: serviceKey,
    body: { email, password, email_confirm: true },
  });
  const payload = await response.json().catch(() => ({}));
  assert.equal(response.status, 200, `Could not create local test user ${label}: ${JSON.stringify(payload)}`);
  assert.match(payload.id || "", /^[0-9a-f-]{36}$/i, "Auth admin API returned no valid user id.");

  const login = await request("/auth/v1/token?grant_type=password", {
    method: "POST",
    body: { email, password },
  });
  const session = await login.json().catch(() => ({}));
  assert.equal(login.status, 200, `Could not sign in local test user ${label}: ${JSON.stringify(session)}`);
  assert.ok(session.access_token, `No access token for local test user ${label}.`);
  return { id: payload.id, accessToken: session.access_token };
}

function psql(sql) {
  const result = spawnSync("psql", [dbUrl, "-X", "-v", "ON_ERROR_STOP=1", "-c", sql], { encoding: "utf8" });
  if (result.status !== 0) {
    throw new Error(`Local psql command failed: ${result.stderr || result.stdout}`);
  }
}

async function deleteTestUser(id) {
  if (!id) return;
  const response = await request(`/auth/v1/admin/users/${id}`, {
    method: "DELETE",
    key: serviceKey,
    bearer: serviceKey,
  });
  if (![200, 204].includes(response.status)) {
    const detail = await response.text().catch(() => "");
    process.stderr.write(`WARN: could not delete disposable auth user ${id}: ${response.status} ${detail}\n`);
  }
}

async function callRpc(name, bearer) {
  return request(`/rest/v1/rpc/${name}`, {
    method: "POST",
    bearer,
    body: {},
  });
}

let owner;
let nonOwner;
const suffix = `${process.env.GITHUB_RUN_ID || "local"}-${randomUUID().slice(0, 8)}`;
try {
  owner = await createTestUser("owner", suffix);
  nonOwner = await createTestUser("nonowner", suffix);

  // The only seeded row is the synthetic owner authorization in this disposable DB.
  psql(`insert into public.platform_admins(user_id, note) values ('${owner.id}'::uuid, 'isolated owner-read RPC smoke test') on conflict (user_id) do nothing;`);

  for (const name of Object.keys(rpcContracts)) {
    const anonymous = await callRpc(name, anonKey);
    assert.ok([401, 403, 404].includes(anonymous.status),
      `Anonymous role unexpectedly accessed ${name}: HTTP ${anonymous.status}`);

    const forbidden = await callRpc(name, nonOwner.accessToken);
    const forbiddenBody = await forbidden.json().catch(() => ({}));
    assert.equal(forbidden.status, 403, `Non-owner was not rejected by ${name}: HTTP ${forbidden.status} ${JSON.stringify(forbiddenBody)}`);
    assert.equal(forbiddenBody.code, "42501", `Unexpected non-owner error from ${name}: ${JSON.stringify(forbiddenBody)}`);

    const response = await callRpc(name, owner.accessToken);
    const payload = await response.json().catch(() => null);
    assert.equal(response.status, 200, `Owner read failed for ${name}: HTTP ${response.status} ${JSON.stringify(payload)}`);
    for (const key of rpcContracts[name]) {
      assert.ok(Array.isArray(payload?.[key]), `${name} did not return array ${key}.`);
    }
    if (name === "commercial_owner_support_dashboard") {
      for (const metric of ["open_cases", "critical_cases", "overdue_cases"]) {
        assert.equal(typeof payload.metrics?.[metric], "number", `Support metric ${metric} is missing or not numeric.`);
      }
    }
    console.log(`PASS ${name}: anon denied, non-owner denied (42501), owner read succeeded.`);
  }
  console.log("PASS all five owner read RPCs against disposable local Supabase.");
} finally {
  if (owner?.id) {
    try { psql(`delete from public.platform_admins where user_id = '${owner.id}'::uuid;`); }
    catch (error) { process.stderr.write(`WARN: owner test-row cleanup failed: ${error.message}\n`); }
  }
  await Promise.all([deleteTestUser(owner?.id), deleteTestUser(nonOwner?.id)]);
}
