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
const directContactEmail=`public-contact-${suffix}@company.test`;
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
    p_reseller_id:null,p_contact_email:directContactEmail,p_contact_phone:'+201000000001',p_mapped_organization_id:null
  });
  assert.ok(directTenantId,"Owner direct-tenant RPC did not return an ID.");
  const directTenantContract=psql("select bt.contact_email || '|' || tm.user_id::text || '|' || tm.member_role || '|' || tm.membership_status from commercial.business_tenants bt join commercial.tenant_memberships tm on tm.tenant_id=bt.id where bt.id='" + directTenantId + "'::uuid and tm.user_id='" + resellerUser.id + "'::uuid");
  assert.equal(directTenantContract,directContactEmail+"|"+resellerUser.id+"|owner|active","Direct tenant must persist public contact email separately and activate the intended owner membership.");

  const directLicenseId=await rpc("commercial_owner_issue_license",owner.token,{
    p_tenant_id:directTenantId,p_product_id:productId,p_plan_id:planId,p_purchased_price:100,
    p_status:"active",p_starts_at:null,p_ends_at:null,p_grace_ends_at:null
  });
  assert.ok(directLicenseId,"Owner direct-license RPC did not return an ID.");

  // A tenant starts pending. Activation and profile capability are explicit owner-only decisions.
  await rpc("commercial_owner_set_tenant_status",owner.token,{p_tenant_id:directTenantId,p_status:"active"});
  await rpc("commercial_owner_set_access_policy",owner.token,{
    p_scope_type:"tenant",p_scope_id:directTenantId,p_capability_key:"tenant.manage_profile",p_is_allowed:true
  });
  const brandSlug=`brand-${suffix}`;
  await rpc("commercial_tenant_update_branding",resellerUser.token,{
    p_tenant_id:directTenantId,p_brand_name:"Direct Fixture Brand",p_logo_url:null,
    p_primary_color:"#123456",p_accent_color:"#abcdef",p_public_slug:brandSlug,p_custom_domain:null
  });
  const brandingState=psql("select t.status || '|' || b.brand_name || '|' || b.primary_color || '|' || b.accent_color || '|' || b.public_slug || '|' || b.public_enabled::text from commercial.business_tenants t join commercial.tenant_branding b on b.tenant_id=t.id where t.id='"+directTenantId+"'::uuid");
  assert.equal(brandingState,"active|Direct Fixture Brand|#123456|#abcdef|"+brandSlug+"|false",
    "Tenant activation and owner branding must persist while public publishing remains disabled.");
  const nonMemberBranding=await api("/rest/v1/rpc/commercial_tenant_update_branding",{
    method:"POST",bearer:owner.token,body:{
      p_tenant_id:directTenantId,p_brand_name:"Unauthorized Change",p_logo_url:null,
      p_primary_color:"#123456",p_accent_color:"#abcdef",p_public_slug:null,p_custom_domain:null
    }
  });
  assert.equal(nonMemberBranding.status,403,"A platform admin without tenant membership must not mutate tenant branding through the tenant RPC.");
  const brandingAudit=psql("select count(*)::text from commercial.audit_log where action='tenant_branding_updated' and entity_table='business_tenants' and entity_id='"+directTenantId+"'::uuid");
  assert.equal(brandingAudit,"1","Tenant branding update must emit its audit event.");

  const resellerId=await rpc("commercial_owner_create_reseller",owner.token,{
    p_owner_user_id:resellerUser.id,p_legal_name:"Isolated Success Flow Reseller",p_collection_mode:"reseller",
    p_contract_starts_at:null,p_contract_ends_at:null
  });
  assert.ok(resellerId,"Owner create-reseller RPC did not return an ID.");
  await rpc("commercial_owner_set_reseller_status",owner.token,{p_reseller_id:resellerId,p_status:"active"});
  // The platform owner must explicitly delegate reseller capabilities before the reseller can create companies or submit finance reports.
  await rpc("commercial_owner_set_access_policy",owner.token,{
    p_scope_type:"reseller",p_scope_id:resellerId,p_capability_key:"reseller.create_companies",p_is_allowed:true
  });
  await rpc("commercial_owner_set_access_policy",owner.token,{
    p_scope_type:"reseller",p_scope_id:resellerId,p_capability_key:"reseller.report_collections",p_is_allowed:true
  });
  await rpc("commercial_owner_set_reseller_collection_mode",owner.token,{p_reseller_id:resellerId,p_collection_mode:"central"});
  await rpc("commercial_owner_set_reseller_collection_mode",owner.token,{p_reseller_id:resellerId,p_collection_mode:"reseller"});
  const grantId=await rpc("commercial_owner_grant_reseller_product",owner.token,{
    p_reseller_id:resellerId,p_product_id:productId,p_max_business_tenants:5,
    p_max_discount_percent:0,p_may_set_customer_price:false,p_valid_from:new Date().toISOString(),p_valid_until:null
  });
  assert.ok(grantId,"Owner grant-product RPC did not return an ID.");
  const resellerTenantId=await rpc("commercial_owner_create_tenant",owner.token,{
    p_display_name:"Reseller Fixture Tenant",p_source_type:"reseller",p_tenant_owner_user_id:resellerUser.id,
    p_reseller_id:resellerId,p_contact_email:`reseller-contact-${suffix}@company.test`,p_contact_phone:'+201000000002',p_mapped_organization_id:null
  });
  const resellerLicenseId=await rpc("commercial_owner_issue_license",owner.token,{
    p_tenant_id:resellerTenantId,p_product_id:productId,p_plan_id:planId,p_purchased_price:100,
    p_status:"active",p_starts_at:null,p_ends_at:null,p_grace_ends_at:null
  });
  await rpc("commercial_owner_set_reseller_financial_terms",owner.token,{
    p_reseller_id:resellerId,p_commission_type:"percent",p_commission_value:10,p_currency:"EGP"
  });

  const now=new Date();
  const periodStart=now.toISOString().slice(0,10);
  const periodEnd=new Date(Date.UTC(now.getUTCFullYear(),now.getUTCMonth()+1,0)).toISOString().slice(0,10);
  const directInvoiceBody={p_license_id:directLicenseId,p_period_start:periodStart,p_period_end:periodEnd,p_amount:100,p_due_at:null};
  const resellerInvoiceBody={p_license_id:resellerLicenseId,p_period_start:periodStart,p_period_end:periodEnd,p_amount:100,p_due_at:null};
  const directInvoiceId=await rpc("commercial_owner_issue_invoice_for_period",owner.token,directInvoiceBody);
  const resellerInvoiceId=await rpc("commercial_owner_issue_invoice_for_period",owner.token,resellerInvoiceBody);
  const duplicateInvoice=await api("/rest/v1/rpc/commercial_owner_issue_invoice_for_period",{method:"POST",bearer:owner.token,body:directInvoiceBody});
  const duplicateBody=await duplicateInvoice.json().catch(()=>({}));
  assert.ok([400,409].includes(duplicateInvoice.status) && duplicateBody.code==="23505","Duplicate invoice for the same billing period must be rejected.");
  const legacyIssue=await api("/rest/v1/rpc/commercial_owner_issue_invoice",{method:"POST",bearer:owner.token,body:{p_license_id:directLicenseId,p_amount:100,p_due_at:null}});
  const legacyIssueBody=await legacyIssue.json().catch(()=>({}));
  assert.equal(legacyIssue.status,403,"Legacy invoice RPC must remain ungranted.");
  assert.equal(legacyIssueBody.code,"42501");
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
  console.log("PASS owner reseller activation, explicit capability delegation, collection-mode edits, product grant and soft revocation.");
  console.log("PASS owner billing-period invoice issuance, duplicate-period rejection, central payment, collection review and remittance confirmation; legacy invoice RPC remains blocked.");
  console.log("PASS expected audit-backed records, seven ledger events, paid invoices and confirmed settlement in disposable local Supabase.");
  console.log("NOTE: this flow tests soft revocation and lifecycle state changes; no hard-delete RPC is exposed.");
} finally {
  // All records and identities are synthetic and discarded when the local Supabase stack is stopped.
}
