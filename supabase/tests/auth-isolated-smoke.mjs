import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";

const base = process.env.SUPABASE_URL;
const anon = process.env.SUPABASE_ANON_KEY;
const service = process.env.SUPABASE_SERVICE_ROLE_KEY;
const db = process.env.SUPABASE_DB_URL;
for (const [name, value] of Object.entries({base, anon, service, db})) {
  assert.ok(value, `Missing ${name}`);
}
const suffix = randomUUID().slice(0, 8);
const password = `T3st-${randomUUID()}-Aa!`;
const users = [
  { email: `auth-a-${suffix}@example.test`, role: "user" },
  { email: `auth-b-${suffix}@example.test`, role: "user" },
  { email: `auth-admin-${suffix}@example.test`, role: "admin" }
];
const created = [];
const request = async (path, {method="GET", key=anon, token, body}={}) => {
  const headers = {"apikey": key, "content-type":"application/json"};
  if (token) headers.authorization = `Bearer ${token}`;
  const response = await fetch(`${base}${path}`, {
    method, headers, body: body === undefined ? undefined : JSON.stringify(body)
  });
  const text = await response.text();
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch {}
  return {response, data, text};
};
const adminCall = async (path, method, body) => request(path, {method, key:service, token:service, body});
const psql = (sql, vars={}) => {
  const args = [db, "-v", "ON_ERROR_STOP=1"];
  for (const [k,v] of Object.entries(vars)) args.push("-v", `${k}=${v}`);
  args.push("-c", sql);
  execFileSync("psql", args, {stdio:"inherit"});
};
try {
  // Admin endpoints must not be callable with only the public key.
  const denied = await request("/auth/v1/admin/users", {method:"GET"});
  assert.equal(denied.response.status, 401, "anon must not access Auth admin API");

  const signup = await request("/auth/v1/signup", {
    method:"POST", body:{email:users[0].email,password}
  });
  assert.ok(signup.response.ok, `public signup failed: ${signup.response.status} ${signup.text}`);
  users[0].id = signup.data?.user?.id ?? signup.data?.id;
  assert.ok(users[0].id, "public signup must return a user id");
  created.push(users[0].id);

  for (const user of users.slice(1)) {
    const made = await adminCall("/auth/v1/admin/users", "POST", {
      email:user.email, password, email_confirm:true,
      app_metadata:{platform_role:user.role}
    });
    assert.ok(made.response.ok, `create user failed: ${made.response.status} ${made.text}`);
    const id = made.data?.id;
    assert.ok(id, "Auth admin response must include user id");
    user.id = id;
    created.push(id);
  }

  for (const user of users) {
    const login = await request("/auth/v1/token?grant_type=password", {
      method:"POST", body:{email:user.email,password}
    });
    assert.ok(login.response.ok, `password login failed for ${user.role}: ${login.text}`);
    user.token = login.data?.access_token;
    assert.ok(user.token, "login must return access token");
  }

  // UUIDs are generated locally by this test run, then validated before safe SQL literal insertion.
  for (const user of users.slice(0,2)) assert.match(user.id, /^[0-9a-f-]{36}$/i, "test user id must be a UUID");
  psql(
    `insert into public.maaref_authz_probe(owner_id, marker) values ('${users[0].id}'::uuid,'row-a'), ('${users[1].id}'::uuid,'row-b')`
  );

  const rowsFor = async token => {
    const result = await request("/rest/v1/maaref_authz_probe?select=marker&order=marker", {token});
    assert.ok(result.response.ok, `RLS read failed: ${result.text}`);
    return (result.data ?? []).map(row => row.marker);
  };
  assert.deepEqual(await rowsFor(users[0].token), ["row-a"], "user A must see only own row");
  assert.deepEqual(await rowsFor(users[1].token), ["row-b"], "user B must see only own row");
  assert.deepEqual(await rowsFor(users[2].token), ["row-a","row-b"], "admin app_metadata role must see both fixture rows");

  const anonymous = await request("/rest/v1/maaref_authz_probe?select=marker");
  assert.ok(anonymous.response.ok, "anon request should be handled by PostgREST");
  assert.deepEqual(anonymous.data, [], "anon must see no protected rows");

  console.log("PASS: public signup, admin-created test accounts, and email/password login (3 accounts)");
  console.log("PASS: anonymous Auth admin API denial");
  console.log("PASS: authenticated owner row isolation (A/B)");
  console.log("PASS: app_metadata admin policy path");
  console.log("PASS: anonymous RLS boundary");
} finally {
  for (const id of created) {
    const deleted = await adminCall(`/auth/v1/admin/users/${id}`, "DELETE");
    if (!deleted.response.ok) console.error(`WARN: cleanup failed for test user ${id}: ${deleted.text}`);
  }
}
