import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { chromium } from 'playwright';

const apiUrl=(process.env.API_URL||'').replace(/\/$/,'');
const anonKey=process.env.ANON_KEY;
const serviceKey=process.env.SERVICE_ROLE_KEY;
assert.ok(apiUrl&&anonKey&&serviceKey,'disposable local Supabase API_URL, ANON_KEY, SERVICE_ROLE_KEY required');
assert.ok(apiUrl.startsWith('http://127.0.0.1:'),'refusing non-local Supabase URL');
const base=process.env.MAAREF_PREVIEW_URL||'http://127.0.0.1:4173';
const runTag='provider-ui-'+(process.env.GITHUB_RUN_ID||Date.now())+'-'+randomUUID().slice(0,8);
const password='Maaref-UI-'+randomUUID()+'-aA1!';
async function request(path,{method='GET',key=anonKey,token=key,body}={}){
 const headers={apikey:key,Authorization:'Bearer '+token};
 if(body!==undefined)headers['Content-Type']='application/json';
 const response=await fetch(apiUrl+path,{method,headers,body:body===undefined?undefined:JSON.stringify(body)});
 const raw=await response.text();let data=raw;try{data=raw?JSON.parse(raw):null;}catch{}
 assert.ok(response.ok,`HTTP ${response.status} for ${path}: ${JSON.stringify(data)}`);
 return data;
}
async function createCompany(label){
 const email=`${runTag}-${label}@example.com`;
 await request('/auth/v1/admin/users',{method:'POST',key:serviceKey,token:serviceKey,body:{email,password,email_confirm:true}});
 const auth=await request('/auth/v1/token?grant_type=password',{method:'POST',body:{email,password}});
 const name=`${runTag} ${label}`;
 const org=await request('/rest/v1/rpc/create_organization_with_owner',{method:'POST',token:auth.access_token,body:{p_name:name,p_account_type:'delivery_company',p_city:'القاهرة'}});
 assert.match(String(org),/^[0-9a-f-]{36}$/i,'organization must be created in disposable database');
 return {email,name,organizationId:String(org)};
}
const companyA=await createCompany('company-a');
const companyB=await createCompany('company-b');
const browser=await chromium.launch({headless:true});
const errors=[];
async function verifyCompany(company,other){
 const context=await browser.newContext({viewport:{width:390,height:844},deviceScaleFactor:1});
 await context.addInitScript(config=>{window.MAAREF_SUPABASE_CONFIG=config;},{url:apiUrl,anonKey});
 const page=await context.newPage();
 page.on('pageerror',e=>errors.push(e.message));
 try{
  const response=await page.goto(base+'/provider.html',{waitUntil:'domcontentloaded',timeout:30000});
  assert.equal(response?.status(),200,'provider portal must load');
  await page.locator('#authEmail').fill(company.email);
  await page.locator('#authPassword').fill(password);
  await page.locator('#signInEmailPassword').click();
  await page.waitForFunction(({name})=>{
   const title=document.querySelector('#welcomeTitle');
   const auth=document.querySelector('#authCard');
   const workspace=document.querySelector('#workspace');
   return !!title&&title.textContent.includes(name)&&auth?.classList.contains('hidden')&&!workspace?.classList.contains('hidden');
  },{name:company.name},{timeout:20000}).catch(async error=>{
   const diagnostics={
    title:await page.locator('#welcomeTitle').innerText().catch(()=>null),
    authStatus:await page.locator('#authStatus').innerText().catch(()=>null),
    workspaceNotice:await page.locator('#workspaceAuthNotice').innerText().catch(()=>null),
    setupStatus:await page.locator('#providerSetupStatus').innerText().catch(()=>null)
   };
   throw new Error('provider workspace did not load for '+company.name+'; diagnostics='+JSON.stringify(diagnostics)+'; '+error.message);
  });
  const title=await page.locator('#welcomeTitle').innerText();
  assert.ok(title.includes(company.name),`signed-in company should see its own workspace: ${title}`);
  const body=await page.locator('body').innerText();
  assert.ok(!body.includes(other.name),`tenant data leak: ${company.name} UI contains other tenant name`);
  await page.screenshot({path:`artifacts/provider-auth-${company.organizationId}.png`,fullPage:true});
  return {company:company.name,ownWorkspaceVisible:true,otherTenantAbsent:true};
 }finally{await context.close();}
}
try{
 const results=[];
 results.push(await verifyCompany(companyA,companyB));
 results.push(await verifyCompany(companyB,companyA));
 assert.deepEqual(errors,[],`browser runtime errors: ${errors.join('; ')}`);
 console.log(JSON.stringify({result:'PASS',mode:'disposable-local-supabase-only',sessions:results.length,results,tenantIsolation:'PASS',runtimeErrors:errors.length},null,2));
}finally{await browser.close();}
