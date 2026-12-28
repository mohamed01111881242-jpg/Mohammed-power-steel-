import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { chromium } from 'playwright';

const apiUrl=(process.env.API_URL||'').replace(/\/$/,'');
const anonKey=process.env.ANON_KEY;
const serviceKey=process.env.SERVICE_ROLE_KEY;
assert.ok(apiUrl&&anonKey&&serviceKey,'disposable local Supabase API_URL, ANON_KEY, SERVICE_ROLE_KEY required');
assert.ok(apiUrl.startsWith('http://127.0.0.1:'),'refusing non-local Supabase URL');
const base=process.env.MAAREF_PREVIEW_URL||'http://127.0.0.1:4173';
const tag='sports-ui-'+(process.env.GITHUB_RUN_ID||Date.now())+'-'+randomUUID().slice(0,8);
const password='Maaref-Sports-'+randomUUID()+'-aA1!';
const errors=[];
async function request(path,{method='GET',key=anonKey,token=key,body,prefer}={}){
 const headers={apikey:key,Authorization:'Bearer '+token};
 if(body!==undefined)headers['Content-Type']='application/json';
 if(prefer)headers.Prefer=prefer;
 const response=await fetch(apiUrl+path,{method,headers,body:body===undefined?undefined:JSON.stringify(body)});
 const raw=await response.text();let data=raw;try{data=raw?JSON.parse(raw):null;}catch{}
 assert.ok(response.ok,`HTTP ${response.status} for ${path}: ${JSON.stringify(data)}`);
 return data;
}
async function createUser(label){
 const email=`${tag}-${label}@example.com`;
 const user=await request('/auth/v1/admin/users',{method:'POST',key:serviceKey,token:serviceKey,body:{email,password,email_confirm:true}});
 const auth=await request('/auth/v1/token?grant_type=password',{method:'POST',body:{email,password}});
 return {email,id:user.id,token:auth.access_token};
}
async function signIn(page,account){
 await page.locator('#email').fill(account.email);
 await page.locator('#password').fill(password);
 await page.locator('#loginForm button[type="submit"]').click();
 await page.waitForFunction(()=>!document.querySelector('#workspace')?.classList.contains('hidden'),{timeout:20000}).catch(async e=>{
  throw new Error('sports owner workspace failed to open: '+(await page.locator('#message').innerText().catch(()=>''))+'; '+e.message);
 });
}
const owner=await createUser('owner');
const customer=await createUser('customer');
const platformAdmin=await createUser('admin');
await request('/rest/v1/platform_admins',{method:'POST',key:serviceKey,token:serviceKey,body:{user_id:platformAdmin.id},prefer:'resolution=merge-duplicates'});
await request('/rest/v1/platform_feature_controls?feature_key=eq.sports_bookings',{method:'PATCH',key:serviceKey,token:serviceKey,body:{enabled:true},prefer:'return=minimal'});

const ownerFacility=await request('/rest/v1/sports_facilities',{method:'POST',token:owner.token,body:{
 owner_user_id:owner.id,name:tag+' Test Sports Center',address:'123 Browser Test Street',city:'Cairo',description:'Disposable browser acceptance fixture'
},prefer:'return=representation'});
const facilityId=ownerFacility[0].id;
const approved=await request('/rest/v1/rpc/sports_admin_set_facility_approval',{method:'POST',token:platformAdmin.token,body:{p_facility_id:facilityId,p_approved:true}});
const courtRows=await request('/rest/v1/sports_courts',{method:'POST',token:owner.token,body:{
 facility_id:facilityId,name:tag+' Test Court',sport_type:'football',surface_type:'artificial grass',capacity:10
},prefer:'return=representation'});
const courtId=courtRows[0].id;
const weekdays=Array.from({length:7},(_,weekday)=>({court_id:courtId,weekday,opens_at:'00:00:00',closes_at:'23:59:00',is_closed:false}));
await request('/rest/v1/sports_court_hours',{method:'POST',token:owner.token,body:weekdays,prefer:'return=minimal'});
const prices=Array.from({length:7},(_,weekday)=>({court_id:courtId,weekday,starts_at:'00:00:00',ends_at:'23:59:00',duration_minutes:60,price:125,currency:'EGP',is_active:true}));
await request('/rest/v1/sports_court_pricing',{method:'POST',token:owner.token,body:prices,prefer:'return=minimal'});

const browser=await chromium.launch({headless:true});
try{
 const ownerContext=await browser.newContext({viewport:{width:390,height:844}});
 await ownerContext.addInitScript(config=>{window.MAAREF_SUPABASE_CONFIG=config;},{url:apiUrl,anonKey});
 const ownerPage=await ownerContext.newPage();
 ownerPage.on('pageerror',e=>errors.push('owner: '+e.message));
 const ownerResponse=await ownerPage.goto(base+'/sports-owner.html',{waitUntil:'domcontentloaded',timeout:30000});
 assert.equal(ownerResponse?.status(),200,'sports owner page must load');
 await signIn(ownerPage,owner);
 await ownerPage.locator('strong').filter({hasText:tag+' Test Sports Center'}).first().waitFor({timeout:15000});
 // Exercise the owner-facing facility creation form and confirm its saved status.
 await ownerPage.locator('#facilityName').fill(tag+' UI Created Center');
 await ownerPage.locator('#facilityAddress').fill('456 Owner UI Test Street');
 await ownerPage.locator('#facilityCity').fill('Cairo');
 await ownerPage.locator('#facilityForm button[type="submit"]').click();
 await ownerPage.getByText('تم إرسال المركز للمراجعة',{exact:false}).waitFor({timeout:15000});
 await ownerPage.locator('#reloadBookings').click();

 const customerContext=await browser.newContext({viewport:{width:390,height:844}});
 await customerContext.addInitScript(config=>{window.MAAREF_SUPABASE_CONFIG=config;},{url:apiUrl,anonKey});
 const customerPage=await customerContext.newPage();
 customerPage.on('pageerror',e=>errors.push('customer: '+e.message));
 const customerResponse=await customerPage.goto(base+'/sports.html',{waitUntil:'domcontentloaded',timeout:30000});
 assert.equal(customerResponse?.status(),200,'sports customer page must load');
 await customerPage.locator('#email').fill(customer.email);
 await customerPage.locator('#password').fill(password);
 await customerPage.locator('#authForm button[type="submit"]').click();
 await customerPage.locator('#authState').getByText(customer.email,{exact:false}).waitFor({timeout:15000});
 await customerPage.locator('#facilityList').getByText(tag+' Test Sports Center',{exact:false}).waitFor({timeout:15000});
 await customerPage.locator('[data-facility]').first().click();
 await customerPage.locator('[data-court]').first().waitFor({timeout:15000});
 await customerPage.locator('[data-court]').first().click();
 const tomorrow=new Date(Date.now()+36*60*60*1000);
 const dateParts=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(tomorrow);
 const dateValues=Object.fromEntries(dateParts.filter(x=>x.type!=='literal').map(x=>[x.type,x.value]));
 const date=`${dateValues.year}-${dateValues.month}-${dateValues.day}`;
 await customerPage.locator('#bookingDate').fill(date);
 await customerPage.locator('[data-slot]').first().waitFor({timeout:15000});
 await customerPage.locator('[data-slot]').first().click();
 await customerPage.locator('#sendBooking').click();
 await customerPage.getByText('تم إرسال طلبك',{exact:false}).waitFor({timeout:15000});

 await ownerPage.locator('#reloadBookings').click();
 await ownerPage.locator('[data-decision="confirmed"]').first().waitFor({timeout:15000});
 await ownerPage.locator('[data-decision="confirmed"]').first().click();
 await ownerPage.getByText('تم تحديث حالة الحجز',{exact:false}).waitFor({timeout:15000});

 await customerPage.reload({waitUntil:'domcontentloaded'});
 await customerPage.locator('[data-cancel]').first().waitFor({timeout:15000});
 customerPage.once('dialog',dialog=>dialog.accept());
 await customerPage.locator('[data-cancel]').first().click();
 await customerPage.getByText('تم إلغاء الحجز',{exact:false}).waitFor({timeout:15000});
 const customerBookings=await customerPage.locator('#myBookings').innerText();
 assert.match(customerBookings,/cancelled|ملغي/i,'customer must see the cancelled booking state');
 assert.deepEqual(errors,[],`sports browser runtime errors: ${errors.join('; ')}`);
 await ownerPage.screenshot({path:'artifacts/sports-owner-browser.png',fullPage:true});
 await customerPage.screenshot({path:'artifacts/sports-customer-browser.png',fullPage:true});
 console.log(JSON.stringify({result:'PASS',mode:'disposable-local-supabase-only',ownerWorkspace:'PASS',ownerFacilityCreate:'PASS',customerBooking:'PASS',ownerApproval:'PASS',customerCancellation:'PASS',runtimeErrors:errors.length},null,2));
 await customerContext.close();await ownerContext.close();
}finally{
 await browser.close();
 await request('/rest/v1/platform_feature_controls?feature_key=eq.sports_bookings',{method:'PATCH',key:serviceKey,token:serviceKey,body:{enabled:false},prefer:'return=minimal'});
}
