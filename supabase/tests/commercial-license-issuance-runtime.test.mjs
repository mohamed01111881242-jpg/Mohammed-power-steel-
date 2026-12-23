// Runs only against disposable local Supabase; never point this test at production.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";

const { API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL } = process.env;
for (const [key, value] of Object.entries({ API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL })) {
  assert.ok(value, `Missing ${key}; license runtime tests require disposable local Supabase.`);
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

async function createUser(label) {
  const email = `license-runtime-${label}-${randomUUID()}@maaref.test`;
  const password = `License-${randomUUID()}-K9!`;
  const created = await api("/auth/v1/admin/users", {
    method: "POST", key: SERVICE_ROLE_KEY, bearer: SERVICE_ROLE_KEY,
    body: { email, password, email_confirm: true },
  });
  const user = await created.json().catch(() => ({}));
  assert.equal(created.status, 200, `Could not create disposable ${label} user: ${JSON.stringify(user)}`);
  const login = await api("/auth/v1/token?grant_type=password", {
    method: "POST", body: { email, password },
  });
  const session = await login.json().catch(() => ({}));
  assert.equal(login.status, 200, `Could not sign in disposable ${label} user: ${JSON.stringify(session)}`);
  return { id: user.id, token: session.access_token };
}

function psql(sql) {
  const result = spawnSync("psql", [DB_URL, "-X", "-At", "-v", "ON_ERROR_STOP=1", "-c", sql], { encoding: "utf8" });
  if (result.status !== 0) throw new Error(result.stderr || result.stdout);
  return result.stdout.trim();
}

async function issueLicense(user, args) {
  const response = await api("/rest/v1/rpc/commercial_owner_issue_license", {
    method: "POST",
    bearer: user.token,
    body: args,
  });
  const payload = await response.json().catch(() => ({}));
  return { status: response.status, payload };
}

const suffix = randomUUID().replaceAll("-", "").slice(0, 12);
const productId = randomUUID();
const planId = randomUUID();
const directPendingTenantId = randomUUID();
const directActiveTenantId = randomUUID();
const resellerId = randomUUID();
const resellerTenantId = randomUUID();
const resellerSecondTenantId = randomUUID();
const grantId = randomUUID();
const olderGrantId = randomUUID();
const legacyGrantId = randomUUID();
let owner;
let nonOwner;

try {
  owner = await createUser("owner");
  nonOwner = await createUser("nonowner");

  psql(`
    insert into public.platform_admins(user_id,note)
    values ('${owner.id}'::uuid,'disposable license runtime fixture')
    on conflict (user_id) do nothing;

    insert into commercial.products(id,code,name,description,product_kind,lifecycle_status)
    values ('${productId}'::uuid,'license_runtime_${suffix}','License Runtime Fixture',
      'Disposable test product','module','pilot');

    insert into commercial.product_plans(id,product_id,code,name,currency,price,billing_period,is_active,terms_snapshot)
    values ('${planId}'::uuid,'${productId}'::uuid,'license_plan_${suffix}','License Runtime Plan',
      'EGP',125,'monthly',true,'{"term_version":7,"support":"test-only"}'::jsonb);

    insert into commercial.plan_entitlements(plan_id,entitlement_key,entitlement_value)
    values ('${planId}'::uuid,'restaurants.max','1'::jsonb);

    insert into commercial.business_tenants(id,display_name,source_type,reseller_id,created_by,status)
    values ('${directPendingTenantId}'::uuid,'Pending License Fixture ${suffix}','direct',null,'${owner.id}'::uuid,'pending'),
           ('${directActiveTenantId}'::uuid,'Active License Fixture ${suffix}','direct',null,'${owner.id}'::uuid,'active');

    insert into commercial.resellers(id,owner_user_id,legal_name,status,collection_mode,contract_starts_at,contract_ends_at)
    values ('${resellerId}'::uuid,'${owner.id}'::uuid,'License Runtime Reseller ${suffix}',
      'active','central',now()-interval '1 day',now()+interval '1 year');

    insert into commercial.business_tenants(id,display_name,source_type,reseller_id,created_by,status)
    values ('${resellerTenantId}'::uuid,'Reseller License Fixture ${suffix}','reseller',
      '${resellerId}'::uuid,'${owner.id}'::uuid,'pending'),
           ('${resellerSecondTenantId}'::uuid,'Reseller Quota Fixture ${suffix}','reseller',
      '${resellerId}'::uuid,'${owner.id}'::uuid,'pending');

    insert into commercial.reseller_product_grants(id,reseller_id,product_id,max_business_tenants,granted_by,valid_from,valid_until,revoked_at,revoked_by)
    values ('${olderGrantId}'::uuid,'${resellerId}'::uuid,'${productId}'::uuid,1,'${owner.id}'::uuid,
      now()-interval '2 days',now()+interval '1 year',null,null),
           ('${grantId}'::uuid,'${resellerId}'::uuid,'${productId}'::uuid,1,'${owner.id}'::uuid,
      now()-interval '1 day',now()+interval '1 year',now(),'${owner.id}'::uuid);
  `);

  const pendingActive = await issueLicense(owner, {
    p_tenant_id: directPendingTenantId,
    p_product_id: productId,
    p_plan_id: planId,
    p_purchased_price: 100,
    p_status: "active",
  });
  assert.equal(pendingActive.status, 400, `Pending tenant must not receive an active license: ${JSON.stringify(pendingActive.payload)}`);
  assert.equal(pendingActive.payload.code, "22023");
  assert.equal(psql(`select count(*) from commercial.tenant_licenses where tenant_id='${directPendingTenantId}'::uuid;`), "0");
  console.log("PASS pending tenant cannot receive an active license.");

  const pending = await issueLicense(owner, {
    p_tenant_id: directPendingTenantId,
    p_product_id: productId,
    p_plan_id: planId,
    p_purchased_price: 100,
    p_status: "pending",
  });
  assert.equal(pending.status, 200, `Pending license issue failed: ${JSON.stringify(pending.payload)}`);
  assert.match(String(pending.payload), /^[0-9a-f-]{36}$/i);
  assert.equal(psql(`select count(*) from commercial.license_entitlements le join commercial.tenant_licenses l on l.id=le.license_id where l.tenant_id='${directPendingTenantId}'::uuid and le.entitlement_key='restaurants.max' and le.entitlement_value='1'::jsonb;`), "1");
  assert.equal(psql(`select (contract_snapshot->>'plan_list_price')||'|'||(contract_snapshot->>'purchased_price')||'|'||(contract_snapshot->>'plan_currency')||'|'||(contract_snapshot->>'billing_period') from commercial.tenant_licenses where id='${pending.payload}'::uuid;`), "125.00|100|EGP|monthly");
  console.log("PASS pending license snapshots plan terms and copies entitlements.");

  const active = await issueLicense(owner, {
    p_tenant_id: directActiveTenantId,
    p_product_id: productId,
    p_plan_id: planId,
    p_purchased_price: 125,
    p_status: "trialing",
  });
  assert.equal(active.status, 200, `Active tenant trial license issue failed: ${JSON.stringify(active.payload)}`);
  assert.equal(psql(`select status from commercial.tenant_licenses where id='${active.payload}'::uuid;`), "trialing");
  console.log("PASS active tenant can receive a trial license.");

  const nonOwnerAttempt = await issueLicense(nonOwner, {
    p_tenant_id: directActiveTenantId,
    p_product_id: productId,
    p_plan_id: planId,
    p_purchased_price: 125,
    p_status: "active",
  });
  assert.equal(nonOwnerAttempt.status, 403, `Non-owner license issuance must be denied: ${JSON.stringify(nonOwnerAttempt.payload)}`);
  assert.equal(nonOwnerAttempt.payload.code, "42501");
  console.log("PASS non-owner cannot issue commercial licenses.");

  const revokedGrantAttempt = await issueLicense(owner, {
    p_tenant_id: resellerTenantId,
    p_product_id: productId,
    p_plan_id: planId,
    p_purchased_price: 100,
    p_status: "pending",
  });
  assert.equal(revokedGrantAttempt.status, 403, `Revoked reseller grant must block license issuance: ${JSON.stringify(revokedGrantAttempt.payload)}`);
  assert.equal(revokedGrantAttempt.payload.code, "42501");
  assert.equal(psql(`select count(*) from commercial.tenant_licenses where tenant_id='${resellerTenantId}'::uuid;`), "0");
  console.log("PASS revoked reseller product grant blocks license issuance.");

  psql(`update commercial.reseller_product_grants set revoked_at=null, revoked_by=null where id='${grantId}'::uuid;`);
  const granted = await issueLicense(owner, {
    p_tenant_id: resellerTenantId,
    p_product_id: productId,
    p_plan_id: planId,
    p_purchased_price: 100,
    p_status: "pending",
  });
  assert.equal(granted.status, 200, `Active reseller grant should permit pending license issue: ${JSON.stringify(granted.payload)}`);
  assert.equal(psql(`select (contract_snapshot->>'collection_mode_snapshot')||'|'||(contract_snapshot->>'reseller_id') from commercial.tenant_licenses where id='${granted.payload}'::uuid;`), `central|${resellerId}`);
  assert.equal(psql(`select count(*) from commercial.audit_log where entity_id='${granted.payload}'::uuid and entity_table='tenant_licenses' and action='license_issued';`), "1");
  console.log("PASS active reseller grant is recorded in the contract snapshot and audit log.");

  const quotaAttempt = await issueLicense(owner, {
    p_tenant_id: resellerSecondTenantId,
    p_product_id: productId,
    p_plan_id: planId,
    p_purchased_price: 100,
    p_status: "pending",
  });
  assert.equal(quotaAttempt.status, 403, `Owner-issued reseller license must respect the one-tenant grant quota: ${JSON.stringify(quotaAttempt.payload)}`);
  assert.equal(quotaAttempt.payload.code, "42501");
  assert.equal(psql(`select count(*) from commercial.tenant_licenses where tenant_id='${resellerSecondTenantId}'::uuid;`), "0");
  console.log("PASS owner-issued reseller license respects max_business_tenants.");

  psql(`
    insert into commercial.reseller_product_grants(
      id,reseller_id,product_id,max_business_tenants,max_discount_percent,may_set_customer_price,
      valid_from,valid_until,granted_by
    ) values (
      '${legacyGrantId}'::uuid,'${resellerId}'::uuid,'${productId}'::uuid,1,0,false,
      now()+interval '2 years',null,'${owner.id}'::uuid
    );
  `);
  const legacyRevoke = await api("/rest/v1/rpc/commercial_owner_revoke_reseller_product_grant", {
    method: "POST",
    bearer: owner.token,
    body: { p_grant_id: legacyGrantId },
  });
  assert.equal(legacyRevoke.status, 204, "Legacy one-argument revoke RPC must remain compatible and return no content.");
  assert.equal(psql(`select (revoked_at is not null)::text||'|'||(revoked_by='${owner.id}'::uuid)::text from commercial.reseller_product_grants where id='${legacyGrantId}'::uuid;`), "true|true");
  assert.equal(psql(`select count(*) from commercial.audit_log where entity_id='${legacyGrantId}'::uuid and entity_table='reseller_product_grants' and action='reseller_product_grant_revoked';`), "1");
  console.log("PASS legacy reseller grant revocation writes revoked_by and an audit event.");

  console.log("PASS commercial license issuance runtime matrix on disposable local Supabase.");
} finally {
  try {
    psql(`
      delete from commercial.license_entitlements where license_id in (
        select id from commercial.tenant_licenses where tenant_id in
          ('${directPendingTenantId}'::uuid,'${directActiveTenantId}'::uuid,'${resellerTenantId}'::uuid,'${resellerSecondTenantId}'::uuid)
      );
      delete from commercial.tenant_licenses where tenant_id in
        ('${directPendingTenantId}'::uuid,'${directActiveTenantId}'::uuid,'${resellerTenantId}'::uuid,'${resellerSecondTenantId}'::uuid);
      delete from commercial.business_tenants where id in
        ('${directPendingTenantId}'::uuid,'${directActiveTenantId}'::uuid,'${resellerTenantId}'::uuid,'${resellerSecondTenantId}'::uuid);
      delete from commercial.reseller_product_grants where id in ('${grantId}'::uuid,'${olderGrantId}'::uuid,'${legacyGrantId}'::uuid);
      delete from commercial.resellers where id='${resellerId}'::uuid;
      delete from commercial.plan_entitlements where plan_id='${planId}'::uuid;
      delete from commercial.product_plans where id='${planId}'::uuid;
      delete from commercial.products where id='${productId}'::uuid;
      delete from public.platform_admins where user_id in ('${owner?.id || randomUUID()}'::uuid,'${nonOwner?.id || randomUUID()}'::uuid);
    `);
  } catch (error) {
    process.stderr.write(`WARN disposable license fixture cleanup: ${error.message}\\n`);
  }
  // The entire local Supabase stack is stopped by the workflow after this test.
  // Avoid deleting Auth users while audit rows may still refer to their actor IDs.
}
