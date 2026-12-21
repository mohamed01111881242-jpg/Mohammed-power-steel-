import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";

const {API_URL,ANON_KEY,SERVICE_ROLE_KEY,DB_URL}=process.env;
for(const [k,v] of Object.entries({API_URL,ANON_KEY,SERVICE_ROLE_KEY,DB_URL})) assert.ok(v,`Missing ${k}`);
assert.match(API_URL,/^http:\/\/(localhost|127\.0\.0\.1):54321$/i,"Refusing non-local API");
assert.match(DB_URL,/^(postgres(ql)?:\/\/)(postgres|[^@]+)@?(127\.0\.0\.1|localhost):54322\//i,"Refusing non-local DB");

async function api(path,{method="GET",key=ANON_KEY,bearer=key,body}={}) {
  return fetch(`${API_URL}${path}`,{method,headers:{apikey:key,Authorization:`Bearer ${bearer}`,...(body===undefined?{}:{"Content-Type":"application/json"})},...(body===undefined?{}:{body:JSON.stringify(body)})});
}
async function createUser(label,suffix) {
  const email=`owner-success-${label}-${suffix}@maaref.test`,password=`Success-${randomUUID()}-H6!`;
  const created=await api("/auth/v1/admin/users",{method:"POST",key:SERVICE_ROLE_KEY,bearer:SERVICE_ROLE_KEY,body:{email,password,email_confirm:true}});
  const user=await created.json(); assert.equal(created.status,200,`Create ${label}: ${JSON.stringify(user)}`);
  const login=await api("/auth/v1/token?grant_type=password",{method:"POST",body:{email,password}});
  const session=await login.json(); assert.equal(login.status,200,`Login ${label}: ${JSON.stringify(session)}`);
  return {id:user.id,token:session.access_token};
}
async function rpc(name,token,body) {
  const response=await api(`/rest/v1/rpc/${name}`,{method:"POST",bearer:token,body});
  const raw=await response.text();
  assert.ok([200,201,204].includes(response.status),`Owner RPC ${name} failed: HTTP ${response.status} ${raw}`);
  return raw ? JSON.parse(raw) : null;
}
function psql(sql) {
  const r=spawnSync("psql",[DB_URL,"-X","-At","-v","ON_ERROR_STOP=1","-c",sql],{encoding:"utf8"});
  if(r.status!==0) throw new Error(r.stderr||r.stdout);
  return r.stdout.trim();
}
const suffix=randomUUID().slice(0,8), productId=randomUUID();
let owner,resellerUser;
try {
  owner=await createUser("platform-owner",suffix);
  resellerUser=await createUser("reseller-owner",suffix);
  psql(`insert into public.platform_admins(user_id,note) values ('${owner.id}'::uuid,'isolated owner success-flow runtime');`);
  psql(`insert into commercial.products(id,code,name,description,product_kind,lifecycle_status) values ('${productId}','success_${suffix}','Success Flow Fixture','Disposable owner flow fixture','module','in_development');`);

  await rpc("commercial_owner_set_product_lifecycle",owner.token,{p_product_id:productId,p_lifecycle_status:"available"});
  const planId=await rpc("commercial_owner_create_product_plan",owner.token,{p_product_id:productId,p_code:`growth_${suffix}`,p_name:"Growth Fixture Plan",p_currency:"EGP",p_price:100,p_billing_period:"monthly",p_is_active:true});
  assert.ok(planId,"Owner product-plan RPC did not return an ID.");

  const directTenantId=await rpc("commercial_owner_create_tenant",owner.token,{
    p_display_name:"Direct Fixture Tenant",p_source_type:"direct",p_tenant_owner_user_id:resellerUser.id,
    p_reseller_id:null,p_contact_email:null,p_contact_phone:null,p_mapped_organization_id:null
  });
  assert.ok(directTenantId,"Owner direct-tenant RPC did not return an ID.");
  const directLicenseId=await rpc("commercial_owner_issue_license",owner.token,{
    p_tenant_id:directTenantId,p_product_id:productId,p_plan_id:planId,p_purchased_price:100,
    p_status:"active",p_starts_at:null,p_ends_at:null,p_grace_ends_at:null
  });
  assert.ok(directLicenseId,"Owner direct-license RPC did not return an ID.");

  const resellerId=await rpc("commercial_owner_create_reseller",owner.token,{
    p_owner_user_id:resellerUser.id,p_legal_name:"Isolated Success Flow Reseller",p_collection_mode:"reseller",
    p_contract_starts_at:null,p_contract_ends_at:null
  });
  assert.ok(resellerId,"Owner create-reseller RPC did not return an ID.");
  await rpc("commercial_owner_set_reseller_status",owner.token,{p_reseller_id:resellerId,p_status:"active"});
  await rpc("commercial_owner_set_reseller_collection_mode",owner.token,{p_reseller_id:resellerId,p_collection_mode:"central"});
  await rpc("commercial_owner_set_reseller_collection_mode",owner.token,{p_reseller_id:resellerId,p_collection_mode:"reseller"});
  const grantId=await rpc("commercial_owner_grant_reseller_product",owner.token,{
    p_reseller_id:resellerId,p_product_id:productId,p_max_business_tenants:5,
    p_max_discount_percent:0,p_may_set_customer_price:false,p_valid_from:new Date().toISOString(),p_valid_until:null
  });
  assert.ok(grantId,"Owner grant-product RPC did not return an ID.");
  const resellerTenantId=await rpc("commercial_owner_create_tenant",owner.token,{
    p_display_name:"Reseller Fixture Tenant",p_source_type:"reseller",p_tenant_owner_user_id:resellerUser.id,
    p_reseller_id:resellerId,p_contact_email:null,p_contact_phone:null,p_mapped_organization_id:null
  });
  const resellerLicenseId=await rpc("commercial_owner_issue_license",owner.token,{
    p_tenant_id:resellerTenantId,p_product_id:productId,p_plan_id:planId,p_purchased_price:100,
    p_status:"active",p_starts_at:null,p_ends_at:null,p_grace_ends_at:null
  });
  await rpc("commercial_owner_set_reseller_financial_terms",owner.token,{
    p_reseller_id:resellerId,p_commission_type:"percent",p_commission_value:10,p_currency:"EGP"
  });

  // Invoice issuance stays disabled for authenticated callers in the replayed ACL.
  // Seed two synthetic invoices as the local database owner to exercise downstream
  // owner payment/review flows without broadening the invoice-issuance grant.
  const directInvoiceId=randomUUID(),resellerInvoiceId=randomUUID();
  psql(`
    insert into commercial.invoices(
      id,invoice_number,tenant_id,license_id,source_type,collection_mode_snapshot,currency,amount,
      commission_type_snapshot,commission_value_snapshot,reseller_commission_amount,maaref_due_amount,issued_by
    ) values
      ('${directInvoiceId}','D-${suffix}','${directTenantId}','${directLicenseId}','direct','direct','EGP',100,'none',0,0,100,'${owner.id}'),
      ('${resellerInvoiceId}','R-${suffix}','${resellerTenantId}','${resellerLicenseId}','reseller','reseller','EGP',100,'percent',10,10,90,'${owner.id}');
    insert into commercial.financial_ledger(invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,metadata)
    values
      ('${directInvoiceId}',null,'${directTenantId}','invoice_issued',100,'EGP','${owner.id}','{"synthetic":true}'),
      ('${resellerInvoiceId}','${resellerId}','${resellerTenantId}','invoice_issued',100,'EGP','${owner.id}','{"synthetic":true}');
  `);
  const issueBlocked=await api("/rest/v1/rpc/commercial_owner_issue_invoice",{method:"POST",bearer:owner.token,body:{p_license_id:directLicenseId,p_amount:100,p_due_at:null}});
  const issueBlockedBody=await issueBlocked.json().catch(()=>({}));
  assert.equal(issueBlocked.status,403,"Invoice issuance RPC must remain ungranted to authenticated callers until separately approved.");
  assert.equal(issueBlockedBody.code,"42501");
  await rpc("commercial_owner_confirm_central_payment",owner.token,{
    p_invoice_id:directInvoiceId,p_amount:100,p_payment_reference:"isolated-central-test"
  });

  const reportId=await rpc("commercial_reseller_report_collection",resellerUser.token,{
    p_invoice_id:resellerInvoiceId,p_amount:100,p_payment_reference:"isolated-collection-test",p_note:"synthetic"
  });
  await rpc("commercial_owner_review_collection_report",owner.token,{
    p_report_id:reportId,p_decision:"verify",p_note:"isolated verified"
  });
  const settlementId=await rpc("commercial_reseller_report_remittance",resellerUser.token,{
    p_invoice_id:resellerInvoiceId,p_amount:90,p_payment_reference:"isolated-remittance-test"
  });
  await rpc("commercial_owner_review_remittance",owner.token,{
    p_settlement_id:settlementId,p_decision:"confirm",p_note:"isolated confirmed"
  });
  await rpc("commercial_owner_revoke_reseller_product_grant",owner.token,{
    p_grant_id:grantId,p_reason:"isolated test completed"
  });
  await rpc("commercial_owner_set_reseller_status",owner.token,{p_reseller_id:resellerId,p_status:"suspended"});

  const checks=psql(`
    select
      (select count(*) from commercial.invoices where id in ('${directInvoiceId}'::uuid,'${resellerInvoiceId}'::uuid) and status='paid')::text
      || ':' ||
      (select count(*) from commercial.financial_ledger where invoice_id in ('${directInvoiceId}'::uuid,'${resellerInvoiceId}'::uuid))::text
      || ':' ||
      (select count(*) from commercial.settlement_records where id='${settlementId}'::uuid and status='confirmed')::text
      || ':' ||
      (select count(*) from commercial.reseller_product_grants where id='${grantId}'::uuid and revoked_at is not null)::text
      || ':' ||
      (select count(*) from commercial.reseller_financial_terms_history where reseller_id='${resellerId}'::uuid)::text
  `);
  assert.equal(checks,"2:7:1:1:1","Owner create/edit/finance/revoke lifecycle did not reach expected persisted state.");
  console.log("PASS owner product lifecycle, plan creation, direct/reseller tenant and license creation.");
  console.log("PASS owner reseller activation, collection-mode edits, product grant and soft revocation.");
  console.log("PASS owner financial terms, central payment, collection review and remittance confirmation; invoice issuance RPC remains blocked by ACL.");
  console.log("PASS expected audit-backed records, seven ledger events, paid invoices and confirmed settlement in disposable local Supabase.");
  console.log("NOTE: this flow tests soft revocation and lifecycle state changes; no hard-delete RPC is exposed.");
} finally {
  // All records and identities are synthetic and discarded when the local Supabase stack is stopped.
}
