import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";

const { API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL } = process.env;
for (const [key,value] of Object.entries({API_URL,ANON_KEY,SERVICE_ROLE_KEY,DB_URL})) assert.ok(value, `Missing ${key}`);
assert.match(API_URL,/^http:\/\/(localhost|127\.0\.0\.1):54321$/i,"Refusing non-local API");
assert.match(DB_URL,/^(postgres(ql)?:\/\/)(postgres|[^@]+)@?(127\.0\.0\.1|localhost):54322\//i,"Refusing non-local DB");

const suffix=randomUUID().slice(0,8);
const ids=Object.fromEntries(["product","plan","tenant","reseller","license","invoice","report","settlement"].map(k=>[k,randomUUID()]));
async function api(path,{method="GET",key=ANON_KEY,bearer=key,body}={}) {
  return fetch(`${API_URL}${path}`,{method,headers:{apikey:key,Authorization:`Bearer ${bearer}`,...(body===undefined?{}:{"Content-Type":"application/json"})},...(body===undefined?{}:{body:JSON.stringify(body)})});
}
async function createUser(label) {
  const email=`owner-audit-${label}-${suffix}@maaref.test`;
  const password=`Audit-${randomUUID()}-Q7!`;
  const created=await api("/auth/v1/admin/users",{method:"POST",key:SERVICE_ROLE_KEY,bearer:SERVICE_ROLE_KEY,body:{email,password,email_confirm:true}});
  const user=await created.json();
  assert.equal(created.status,200,`Create ${label}: ${JSON.stringify(user)}`);
  const login=await api("/auth/v1/token?grant_type=password",{method:"POST",body:{email,password}});
  const session=await login.json();
  assert.equal(login.status,200,`Login ${label}: ${JSON.stringify(session)}`);
  return {id:user.id,token:session.access_token};
}
function psql(sql) {
  const r=spawnSync("psql",[DB_URL,"-X","-v","ON_ERROR_STOP=1","-At","-c",sql],{encoding:"utf8"});
  if(r.status!==0) throw new Error(r.stderr||r.stdout);
  return r.stdout.trim();
}
let owner,nonOwner;
try {
  owner=await createUser("owner");
  nonOwner=await createUser("nonowner");
  psql(`insert into public.platform_admins(user_id,note) values ('${owner.id}'::uuid,'isolated audit coverage runtime test');`);

  const id=ids;
  psql(`
    insert into commercial.products(id,code,name,description,product_kind,lifecycle_status)
    values ('${id.product}','audit_${suffix}','Audit Fixture','Disposable fixture','module','available');
    insert into commercial.product_plans(id,product_id,code,name,currency,price,billing_period,is_active)
    values ('${id.plan}','${id.product}','fixture','Fixture Plan','EGP',100,'monthly',true);
    insert into commercial.business_tenants(id,display_name,source_type,created_by,status)
    values ('${id.tenant}','Audit Fixture Tenant','direct','${owner.id}','active');
    insert into commercial.resellers(id,owner_user_id,legal_name,status,collection_mode)
    values ('${id.reseller}','${owner.id}','Audit Fixture Reseller','pending','central');
    insert into commercial.tenant_licenses(
      id,tenant_id,product_id,plan_id,status,currency,purchased_price,
      collection_mode_snapshot,created_by
    ) values (
      '${id.license}','${id.tenant}','${id.product}','${id.plan}','active','EGP',100,
      'direct','${owner.id}'
    );
  `);

  const triggerCounts=psql(`
    select
      (select count(*) from pg_trigger where tgrelid='commercial.tenant_licenses'::regclass and not tgisinternal and tgname in ('commercial_licenses_audit','commercial_tenant_licenses_audit'))::text
      || ':' ||
      (select count(*) from pg_trigger where tgrelid='commercial.owner_access_policies'::regclass and not tgisinternal and tgname='commercial_owner_access_policies_audit')::text
  `);
  assert.equal(triggerCounts,"1:0","Duplicate generic audit triggers must be removed.");

  const licenseAudit=psql(`select count(*) from commercial.audit_log where entity_table='tenant_licenses' and entity_id='${id.license}'::uuid`);
  assert.equal(licenseAudit,"1","One license insert must create exactly one audit event.");

  psql(`
    insert into commercial.invoices(
      id,invoice_number,tenant_id,license_id,source_type,collection_mode_snapshot,currency,amount,
      commission_type_snapshot,commission_value_snapshot,reseller_commission_amount,maaref_due_amount,issued_by
    ) values (
      '${id.invoice}','AUDIT-${suffix}','${id.tenant}','${id.license}','direct','direct','EGP',100,
      'none',0,0,100,'${owner.id}'
    );
    update commercial.invoices set status='void' where id='${id.invoice}';
    insert into commercial.collection_reports(id,invoice_id,reseller_id,reported_amount,currency,reported_by)
    values ('${id.report}','${id.invoice}','${id.reseller}',100,'EGP','${owner.id}');
    update commercial.collection_reports
      set status='rejected',reviewed_by='${owner.id}',reviewed_at=now()
      where id='${id.report}';
    insert into commercial.settlement_records(id,invoice_id,reseller_id,amount,currency,created_by)
    values ('${id.settlement}','${id.invoice}','${id.reseller}',100,'EGP','${owner.id}');
    update commercial.settlement_records
      set status='rejected',confirmed_by='${owner.id}',confirmed_at=now()
      where id='${id.settlement}';
    insert into commercial.reseller_financial_terms(reseller_id,commission_type,commission_value,currency,updated_by)
    values ('${id.reseller}','percent',5,'EGP','${owner.id}');
    update commercial.reseller_financial_terms set commission_value=7,updated_at=now()
      where reseller_id='${id.reseller}';
  `);

  for (const [table,entity] of [["invoices",id.invoice],["collection_reports",id.report],["settlement_records",id.settlement]]) {
    const count=psql(`select count(*) from commercial.audit_log where entity_table='${table}' and entity_id='${entity}'::uuid`);
    assert.equal(count,"2",`${table} insert+update should produce two audit events`);
    const snapshots=psql(`select count(*) from commercial.audit_log where entity_table='${table}' and entity_id='${entity}'::uuid and metadata ? 'before' and metadata ? 'after'`);
    assert.equal(snapshots,"2",`${table} audit events should carry before/after snapshot keys`);
  }
  const history=psql(`select count(*) from commercial.reseller_financial_terms_history where reseller_id='${id.reseller}'`);
  assert.equal(history,"2","Financial terms insert+update must create two immutable history entries.");

  const anonymous=await api("/rest/v1/rpc/commercial_owner_set_access_policy",{method:"POST",body:{p_scope_type:"reseller",p_scope_id:id.reseller,p_capability_key:"reseller.view_companies",p_is_allowed:true}});
  assert.ok([401,403].includes(anonymous.status),`Anonymous mutation unexpectedly allowed: ${anonymous.status}`);
  const denied=await api("/rest/v1/rpc/commercial_owner_set_access_policy",{method:"POST",bearer:nonOwner.token,body:{p_scope_type:"reseller",p_scope_id:id.reseller,p_capability_key:"reseller.view_companies",p_is_allowed:true}});
  const deniedBody=await denied.json().catch(()=>({}));
  assert.equal(denied.status,403,`Non-owner mutation was not denied: ${JSON.stringify(deniedBody)}`);
  assert.equal(deniedBody.code,"42501");
  const allowed=await api("/rest/v1/rpc/commercial_owner_set_access_policy",{method:"POST",bearer:owner.token,body:{p_scope_type:"reseller",p_scope_id:id.reseller,p_capability_key:"reseller.view_companies",p_is_allowed:true}});
  assert.ok([200,204].includes(allowed.status),`Owner policy mutation failed: ${allowed.status} ${await allowed.text()}`);
  const policyAudit=psql(`select count(*) from commercial.audit_log where action='owner_access_policy_changed' and entity_table='owner_access_policies' and entity_id='${id.reseller}'::uuid`);
  assert.equal(policyAudit,"1","One owner policy mutation must produce exactly one explicit audit event.");

  console.log("PASS duplicate license audit trigger removed; one license mutation creates one audit event.");
  console.log("PASS finance invoice, collection and settlement insert/update events include before/after snapshots.");
  console.log("PASS reseller financial terms insert/update creates immutable history entries.");
  console.log("PASS anonymous and non-owner policy mutations denied; owner allowed with exactly one audit event.");
  console.log("NOTE: all fixtures are synthetic and remain only in the disposable local Supabase instance.");
} finally {
  // The entire database is disposable and stopped by the workflow after this test.
}
