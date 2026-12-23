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
  const email=`owner-mutation-${label}-${suffix}@maaref.test`,password=`Mutation-${randomUUID()}-R4!`;
  const created=await api("/auth/v1/admin/users",{method:"POST",key:SERVICE_ROLE_KEY,bearer:SERVICE_ROLE_KEY,body:{email,password,email_confirm:true}});
  const user=await created.json(); assert.equal(created.status,200,`Create ${label}: ${JSON.stringify(user)}`);
  const login=await api("/auth/v1/token?grant_type=password",{method:"POST",body:{email,password}});
  const session=await login.json(); assert.equal(login.status,200,`Login ${label}: ${JSON.stringify(session)}`);
  return {id:user.id,token:session.access_token};
}
function psql(sql) {
  const r=spawnSync("psql",[DB_URL,"-X","-At","-v","ON_ERROR_STOP=1","-c",sql],{encoding:"utf8"});
  if(r.status!==0) throw new Error(r.stderr||r.stdout);
  return r.stdout.trim();
}
const id=()=>randomUUID();
const u=id(),p=id(),r=id(),g=id(),t=id(),plan=id(),inv=id(),rep=id(),sett=id();
const calls=[
 ["commercial_owner_create_reseller",{p_owner_user_id:u,p_legal_name:"Permission Fixture",p_collection_mode:"central"}],
 ["commercial_owner_grant_reseller_product",{p_reseller_id:r,p_product_id:p,p_max_business_tenants:1,p_max_discount_percent:0,p_may_set_customer_price:false}],
 ["commercial_owner_create_tenant",{p_display_name:"Permission Fixture",p_source_type:"direct",p_tenant_owner_user_id:u}],
 ["commercial_owner_issue_license",{p_tenant_id:t,p_product_id:p,p_plan_id:plan,p_purchased_price:1}],
 ["commercial_owner_set_reseller_status",{p_reseller_id:r,p_status:"suspended"}],
 ["commercial_owner_set_reseller_collection_mode",{p_reseller_id:r,p_collection_mode:"central"}],
 ["commercial_owner_revoke_reseller_product_grant",{p_grant_id:g,p_reason:"permission probe"}],
 ["commercial_owner_set_product_lifecycle",{p_product_id:p,p_lifecycle_status:"retired"}],
 ["commercial_owner_create_product_plan",{p_product_id:p,p_code:"permission_fixture",p_name:"Permission Fixture",p_currency:"EGP",p_price:1,p_billing_period:"monthly",p_is_active:true}],
 ["commercial_owner_set_reseller_financial_terms",{p_reseller_id:r,p_commission_type:"none",p_commission_value:0,p_currency:"EGP"}],
 ["commercial_owner_issue_invoice",{p_license_id:g,p_amount:1,p_due_at:null}],
 ["commercial_owner_review_collection_report",{p_report_id:rep,p_decision:"rejected",p_note:"permission probe"}],
 ["commercial_owner_confirm_central_payment",{p_invoice_id:inv,p_amount:1,p_payment_reference:"permission-probe"}],
 ["commercial_owner_review_remittance",{p_settlement_id:sett,p_decision:"rejected",p_note:"permission probe"}],
 ["commercial_owner_set_access_policy",{p_scope_type:"reseller",p_scope_id:r,p_capability_key:"reseller.view_companies",p_is_allowed:false}],
];
const suffix=randomUUID().slice(0,8);
let owner,nonOwner;
try {
 owner=await createUser("owner",suffix); nonOwner=await createUser("nonowner",suffix);
 psql(`insert into public.platform_admins(user_id,note) values ('${owner.id}'::uuid,'isolated owner mutation permission matrix') on conflict (user_id) do nothing;`);
 const before=psql("select count(*) from commercial.audit_log");
 for(const [name,body] of calls) {
   const anon=await api(`/rest/v1/rpc/${name}`,{method:"POST",body});
   assert.ok([401,403,404].includes(anon.status),`Anonymous unexpectedly reached ${name}: HTTP ${anon.status}`);
   const denied=await api(`/rest/v1/rpc/${name}`,{method:"POST",bearer:nonOwner.token,body});
   const payload=await denied.json().catch(()=>({}));
   assert.ok([403,404].includes(denied.status),`Non-owner unexpectedly reached ${name}: HTTP ${denied.status} ${JSON.stringify(payload)}`);
   if(denied.status===403) assert.equal(payload.code,"42501",`Unexpected denial for ${name}: ${JSON.stringify(payload)}`);
   console.log(`PASS mutation guard ${name}: anonymous and non-owner denied.`);
 }
 const after=psql("select count(*) from commercial.audit_log");
 assert.equal(after,before,"Rejected permission probes must not create audit events or mutate commercial state.");
 console.log(`PASS owner mutation permission matrix: ${calls.length} RPCs denied to anonymous and non-owner identities with no audit side effects.`);
} finally {
 // Synthetic auth identities and their platform-admin marker live only in the disposable database.
}
