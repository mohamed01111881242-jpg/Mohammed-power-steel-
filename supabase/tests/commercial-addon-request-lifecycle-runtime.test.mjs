// Runtime authorization and lifecycle tests against disposable local Supabase only.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";

const { API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL } = process.env;
for (const [key,value] of Object.entries({API_URL,ANON_KEY,SERVICE_ROLE_KEY,DB_URL})) {
  assert.ok(value, `Missing ${key}; add-on runtime tests require disposable local Supabase.`);
}
assert.match(API_URL,/^http:\/\/(localhost|127\.0\.0\.1):54321$/i,"Refusing non-local API URL.");
assert.match(DB_URL,/^(postgres(ql)?:\/\/)(postgres|[^@]+)@?(127\.0\.0\.1|localhost):54322\//i,"Refusing non-local DB URL.");

async function api(path,{method="GET",key=ANON_KEY,bearer=key,body}={}) {
  return fetch(`${API_URL}${path}`,{
    method,headers:{apikey:key,Authorization:`Bearer ${bearer}`,...(body===undefined?{}:{"Content-Type":"application/json"})},
    ...(body===undefined?{}:{body:JSON.stringify(body)})
  });
}
async function createUser(label) {
  const email=`addon-runtime-${label}-${randomUUID()}@maaref.test`;
  const password=`Addon-${randomUUID()}-K9!`;
  const created=await api("/auth/v1/admin/users",{method:"POST",key:SERVICE_ROLE_KEY,bearer:SERVICE_ROLE_KEY,
    body:{email,password,email_confirm:true}});
  const user=await created.json().catch(()=>({}));
  assert.equal(created.status,200,`Could not create ${label}: ${JSON.stringify(user)}`);
  const login=await api("/auth/v1/token?grant_type=password",{method:"POST",body:{email,password}});
  const session=await login.json().catch(()=>({}));
  assert.equal(login.status,200,`Could not sign in ${label}: ${JSON.stringify(session)}`);
  return {id:user.id,token:session.access_token};
}
function psql(sql) {
  const result=spawnSync("psql",[DB_URL,"-X","-At","-v","ON_ERROR_STOP=1","-c",sql],{encoding:"utf8"});
  if(result.status!==0) throw new Error(result.stderr||result.stdout);
  return result.stdout.trim();
}
async function rpc(user,name,args) {
  const response=await api(`/rest/v1/rpc/${name}`,{method:"POST",bearer:user.token,body:args});
  const payload=await response.json().catch(()=>null);
  return {status:response.status,payload};
}
const suffix=randomUUID().replaceAll("-","").slice(0,12);
const productId=randomUUID(),planId=randomUUID(),devProductId=randomUUID(),devPlanId=randomUUID(),tenantA=randomUUID(),tenantB=randomUUID();
let platformOwner,tenantOwnerA,tenantOwnerB,memberA,outsider;
try {
  [platformOwner,tenantOwnerA,tenantOwnerB,memberA,outsider]=await Promise.all([
    createUser("platform-owner"),createUser("tenant-owner-a"),createUser("tenant-owner-b"),
    createUser("tenant-member-a"),createUser("outsider")
  ]);
  psql(`
    insert into public.platform_admins(user_id,note)
    values ('${platformOwner.id}'::uuid,'disposable add-on lifecycle test')
    on conflict(user_id) do nothing;
    insert into commercial.products(id,code,name,description,product_kind,lifecycle_status)
    values ('${productId}'::uuid,'addon_runtime_${suffix}','Addon Runtime Fixture',
      'Disposable runtime test product','module','pilot');
    insert into commercial.product_plans(id,product_id,code,name,currency,price,billing_period,is_active)
    values ('${planId}'::uuid,'${productId}'::uuid,'addon_plan_${suffix}',
      'Addon Runtime Plan','EGP',150,'monthly',true);
    insert into commercial.products(id,code,name,description,product_kind,lifecycle_status)
    values ('${devProductId}'::uuid,'menu_dev_${suffix}','Development Add-on Fixture',
      'Must not be approved before pilot','module','in_development');
    insert into commercial.product_plans(id,product_id,code,name,currency,price,billing_period,is_active)
    values ('${devPlanId}'::uuid,'${devProductId}'::uuid,'addon_dev_plan_${suffix}',
      'Development Add-on Plan','EGP',50,'monthly',true);
    insert into commercial.business_tenants(id,display_name,source_type,created_by,status)
    values ('${tenantA}'::uuid,'Addon Tenant A ${suffix}','direct','${platformOwner.id}'::uuid,'active'),
           ('${tenantB}'::uuid,'Addon Tenant B ${suffix}','direct','${platformOwner.id}'::uuid,'active');
    insert into commercial.tenant_memberships(tenant_id,user_id,member_role,membership_status,invited_by,activated_at)
    values ('${tenantA}'::uuid,'${tenantOwnerA.id}'::uuid,'owner','active','${platformOwner.id}'::uuid,now()),
           ('${tenantA}'::uuid,'${memberA.id}'::uuid,'member','active','${platformOwner.id}'::uuid,now()),
           ('${tenantB}'::uuid,'${tenantOwnerB.id}'::uuid,'owner','active','${platformOwner.id}'::uuid,now());
  `);

  const catalog=await rpc(tenantOwnerA,"commercial_tenant_list_addon_catalog",{p_tenant_id:tenantA});
  assert.equal(catalog.status,200,`Tenant catalog failed: ${JSON.stringify(catalog.payload)}`);
  assert.ok(catalog.payload.some(item=>item.product_id===productId));
  const crossCatalog=await rpc(tenantOwnerA,"commercial_tenant_list_addon_catalog",{p_tenant_id:tenantB});
  assert.equal(crossCatalog.status,403,"Tenant A must not inspect Tenant B catalog scope.");
  console.log("PASS tenant-scoped optional module catalog.");

  const devRequest=await rpc(tenantOwnerA,"commercial_tenant_submit_addon_request",{
    p_tenant_id:tenantA,p_product_id:devProductId,p_idempotency_key:randomUUID(),
    p_requested_plan_id:devPlanId,p_request_note:"early interest",p_requested_configuration:{}
  });
  assert.equal(devRequest.status,200);
  const prematureApproval=await rpc(platformOwner,"commercial_owner_review_addon_request",{
    p_request_id:devRequest.payload,p_decision:"approved",p_decision_mode:"paid",
    p_approved_plan_id:devPlanId,p_decision_note:"must wait for pilot"
  });
  assert.equal(prematureApproval.status,400,"In-development add-on cannot be approved.");
  const needsInfo=await rpc(platformOwner,"commercial_owner_review_addon_request",{
    p_request_id:devRequest.payload,p_decision:"needs_information",p_decision_note:"awaiting release gate"
  });
  assert.equal(needsInfo.status,204);
  console.log("PASS development add-on requests cannot be approved before pilot/availability.");

  const idempotencyKey=randomUUID();
  const payload={p_tenant_id:tenantA,p_product_id:productId,p_idempotency_key:idempotencyKey,
    p_requested_plan_id:planId,p_request_note:"نحتاج إضافة التقارير",p_requested_configuration:{branches:2}};
  const submitted=await rpc(tenantOwnerA,"commercial_tenant_submit_addon_request",payload);
  assert.equal(submitted.status,200,`Tenant owner submit failed: ${JSON.stringify(submitted.payload)}`);
  assert.match(String(submitted.payload),/^[0-9a-f-]{36}$/i);
  const duplicate=await rpc(tenantOwnerA,"commercial_tenant_submit_addon_request",payload);
  assert.equal(duplicate.status,200);
  assert.equal(duplicate.payload,submitted.payload,"Same idempotency key must return the same request.");
  console.log("PASS tenant owner can submit and duplicate submit is idempotent.");

  const mismatch=await rpc(tenantOwnerA,"commercial_tenant_submit_addon_request",{
    ...payload,p_request_note:"different payload"
  });
  assert.equal(mismatch.status,400,"Reused key with changed payload must be rejected.");
  const memberAttempt=await rpc(memberA,"commercial_tenant_submit_addon_request",{
    ...payload,p_idempotency_key:randomUUID()
  });
  assert.equal(memberAttempt.status,403,"Ordinary tenant member cannot submit add-on requests.");
  const crossTenant=await rpc(tenantOwnerA,"commercial_tenant_list_addon_requests",{p_tenant_id:tenantB});
  assert.equal(crossTenant.status,403,"Tenant A must not read Tenant B requests.");
  const outsiderList=await rpc(outsider,"commercial_tenant_list_addon_requests",{p_tenant_id:tenantA});
  assert.equal(outsiderList.status,403,"Outsider must not read tenant requests.");
  console.log("PASS payload mismatch, non-owner, cross-tenant and outsider access are denied.");

  const nonOwnerQueue=await rpc(tenantOwnerA,"commercial_owner_list_addon_requests",{p_status:null,p_limit:50,p_offset:0});
  assert.equal(nonOwnerQueue.status,403,"Tenant owner cannot access platform owner queue.");
  const queue=await rpc(platformOwner,"commercial_owner_list_addon_requests",{p_status:"submitted",p_limit:50,p_offset:0});
  assert.equal(queue.status,200,`Platform owner queue failed: ${JSON.stringify(queue.payload)}`);
  assert.ok(Array.isArray(queue.payload));
  assert.ok(queue.payload.some(row=>row.id===submitted.payload));
  console.log("PASS owner-only review queue is isolated.");

  const approved=await rpc(platformOwner,"commercial_owner_review_addon_request",{
    p_request_id:submitted.payload,p_decision:"approved",p_decision_mode:"paid",
    p_approved_plan_id:planId,p_decision_note:"approved in isolated test"
  });
  assert.equal(approved.status,204,`Owner approval failed: ${JSON.stringify(approved.payload)}`);
  const activated=await rpc(platformOwner,"commercial_owner_activate_addon_request",{
    p_request_id:submitted.payload,p_license_status:"active",p_purchased_price:150,
    p_starts_at:new Date().toISOString(),p_ends_at:null,p_grace_ends_at:null
  });
  assert.equal(activated.status,200,`Activation failed: ${JSON.stringify(activated.payload)}`);
  assert.match(String(activated.payload),/^[0-9a-f-]{36}$/i);
  const activatedAgain=await rpc(platformOwner,"commercial_owner_activate_addon_request",{
    p_request_id:submitted.payload,p_license_status:"active",p_purchased_price:150,
    p_starts_at:new Date().toISOString(),p_ends_at:null,p_grace_ends_at:null
  });
  assert.equal(activatedAgain.status,200);
  assert.equal(activatedAgain.payload,activated.payload,"Repeated activation must return the same license.");
  assert.equal(psql(`select count(*) from commercial.tenant_licenses where id='${activated.payload}'::uuid and tenant_id='${tenantA}'::uuid and product_id='${productId}'::uuid and status='active';`),"1");
  assert.equal(psql(`select count(*) from commercial.audit_log where entity_table='addon_requests' and entity_id='${submitted.payload}'::uuid and action in ('addon_request_submitted','addon_request_reviewed','addon_request_activated');`),"3");
  const duplicateEntitlement=await rpc(tenantOwnerA,"commercial_tenant_submit_addon_request",{
    ...payload,p_idempotency_key:randomUUID()
  });
  assert.equal(duplicateEntitlement.status,400,"An existing effective license must block a duplicate request.");
  const tenantHistory=await rpc(tenantOwnerA,"commercial_tenant_list_addon_requests",{p_tenant_id:tenantA});
  assert.equal(tenantHistory.status,200);
  assert.equal(tenantHistory.payload[0].status,"active");
  console.log("PASS owner approval activates one canonical license, is idempotent, and audits all transitions.");
} finally {
  // The disposable local stack is stopped by the workflow; its data is discarded.
}
