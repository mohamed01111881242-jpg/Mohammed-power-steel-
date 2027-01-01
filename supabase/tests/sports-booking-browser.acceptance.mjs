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
 await ownerPage.locator('#sportsOpsFacilities [data-facility-edit="'+facilityId+'"]').waitFor({timeout:15000});
 await ownerPage.locator('#sportsOpsCourts [data-court-edit="'+courtId+'"]').waitFor({timeout:15000});

 await ownerPage.locator('#adminPanel').waitFor({state:'hidden',timeout:10000});

 // Platform-admin approval UI: approve, revoke, and approve again. Facility owners must not see this panel.
 let adminContext=await browser.newContext({viewport:{width:390,height:844}});
 await adminContext.addInitScript(config=>{window.MAAREF_SUPABASE_CONFIG=config;},{url:apiUrl,anonKey});
 let adminPage=await adminContext.newPage();
 adminPage.on('pageerror',e=>errors.push('admin: '+e.message));
 const adminResponse=await adminPage.goto(base+'/sports-owner.html',{waitUntil:'domcontentloaded',timeout:30000});
 assert.equal(adminResponse?.status(),200,'sports admin page must load');
 await signIn(adminPage,platformAdmin);
 await adminPage.locator('#adminPanel').waitFor({state:'visible',timeout:15000});
 await adminPage.locator('#freeCancelHours').waitFor({timeout:15000});
 await adminPage.locator('#freeCancelHours').fill('36');
 await adminPage.locator('#saveCancelPolicy').click();
 await adminPage.locator('#message').getByText('تم حفظ مهلة الإلغاء',{exact:false}).waitFor({timeout:15000});
 let cancellationPolicy=await request('/rest/v1/rpc/sports_admin_get_booking_cancellation_policy',{method:'POST',token:platformAdmin.token,body:{}});
 assert.equal(Number(cancellationPolicy[0].free_cancel_hours),36,'platform admin should update the free cancellation window');
 const deniedCancellationPolicy=await fetch(apiUrl+'/rest/v1/rpc/sports_admin_set_booking_cancellation_hours',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({p_hours:48})});
 assert.ok([401,403].includes(deniedCancellationPolicy.status),'facility owner must not change platform cancellation policy');
 await adminPage.locator('#freeCancelHours').fill('24');
 await adminPage.locator('#saveCancelPolicy').click();
 await adminPage.locator('#message').getByText('تم حفظ مهلة الإلغاء',{exact:false}).waitFor({timeout:15000});
 cancellationPolicy=await request('/rest/v1/rpc/sports_admin_get_booking_cancellation_policy',{method:'POST',token:platformAdmin.token,body:{}});
 assert.equal(Number(cancellationPolicy[0].free_cancel_hours),24,'test must restore the default cancellation policy');
 await adminPage.locator('#adminList [data-approve="'+facilityId+'"]').waitFor({timeout:15000});
 await adminPage.locator('#adminList [data-approve="'+facilityId+'"]').click();
 await adminPage.locator('#message').getByText('تم اعتماد المركز.',{exact:false}).waitFor({timeout:15000});
 let approvalRows=await request('/rest/v1/sports_facilities?id=eq.'+facilityId+'&select=id,is_approved',{token:platformAdmin.token});
 assert.equal(approvalRows[0].is_approved,true,'platform admin should approve a submitted facility');
 await adminPage.locator('#adminList [data-unapprove="'+facilityId+'"]').click();
 await adminPage.locator('#message').getByText('تم إلغاء اعتماد المركز.',{exact:false}).waitFor({timeout:15000});
 approvalRows=await request('/rest/v1/sports_facilities?id=eq.'+facilityId+'&select=id,is_approved',{token:platformAdmin.token});
 assert.equal(approvalRows[0].is_approved,false,'platform admin should be able to revoke approval');
 await adminPage.locator('#adminList [data-approve="'+facilityId+'"]').click();
 await adminPage.locator('#message').getByText('تم اعتماد المركز.',{exact:false}).waitFor({timeout:15000});
 approvalRows=await request('/rest/v1/sports_facilities?id=eq.'+facilityId+'&select=id,is_approved',{token:platformAdmin.token});
 assert.equal(approvalRows[0].is_approved,true,'platform admin should be able to re-approve the facility');

 async function answerPrompts(answers, action) {
  let index=0;
  const handler=async dialog=>{const answer=answers[index++];await dialog.accept(String(answer));};
  ownerPage.on('dialog',handler);
  try { await action(); } finally { ownerPage.off('dialog',handler); }
  assert.equal(index,answers.length,'all expected edit prompts should be displayed');
 }
 async function readOne(path) {
  const rows=await request(path,{token:owner.token});
  assert.equal(rows.length,1,'expected exactly one disposable row for '+path);
  return rows[0];
 }

 // Facility edit and active/inactive lifecycle.
 await answerPrompts([tag+' Edited Sports Center','123 Updated Browser Test Street','Cairo','01000000000'],async()=>{
  await ownerPage.locator('#sportsOpsFacilities [data-facility-edit="'+facilityId+'"]').click();
 });
 await ownerPage.locator('#message').getByText('تم تحديث بيانات المركز.',{exact:false}).waitFor({timeout:15000});
 let facilityState=await readOne('/rest/v1/sports_facilities?id=eq.'+facilityId+'&select=id,name,address,city,phone,is_active');
 assert.equal(facilityState.name,tag+' Edited Sports Center');
 assert.equal(facilityState.address,'123 Updated Browser Test Street');
 await ownerPage.locator('#sportsOpsFacilities [data-facility-toggle="'+facilityId+'"]').click();
 await ownerPage.locator('#message').getByText('تم إيقاف المركز',{exact:false}).waitFor({timeout:15000});
 facilityState=await readOne('/rest/v1/sports_facilities?id=eq.'+facilityId+'&select=id,is_active');
 assert.equal(facilityState.is_active,false,'facility should be disabled by owner');
 await ownerPage.locator('#sportsOpsFacilities [data-facility-toggle="'+facilityId+'"]').click();
 await ownerPage.locator('#message').getByText('تم تفعيل المركز',{exact:false}).waitFor({timeout:15000});
 facilityState=await readOne('/rest/v1/sports_facilities?id=eq.'+facilityId+'&select=id,is_active');
 assert.equal(facilityState.is_active,true,'facility should be re-enabled by owner');

 // Court edit and active/inactive lifecycle.
 await answerPrompts([tag+' Edited Court','synthetic turf','12'],async()=>{
  await ownerPage.locator('#sportsOpsCourts [data-court-edit="'+courtId+'"]').click();
 });
 await ownerPage.locator('#message').getByText('تم تحديث الملعب.',{exact:false}).waitFor({timeout:15000});
 let courtState=await readOne('/rest/v1/sports_courts?id=eq.'+courtId+'&select=id,name,surface_type,capacity,is_active');
 assert.equal(courtState.name,tag+' Edited Court');
 assert.equal(courtState.capacity,12);
 await ownerPage.locator('#sportsOpsCourts [data-court-off="'+courtId+'"]').click();
 await ownerPage.locator('#message').getByText('تم إيقاف استقبال حجوزات جديدة لهذا الملعب',{exact:false}).waitFor({timeout:15000});
 courtState=await readOne('/rest/v1/sports_courts?id=eq.'+courtId+'&select=id,is_active');
 assert.equal(courtState.is_active,false,'court should be disabled by owner');
 await ownerPage.locator('#sportsOpsCourts [data-court-off="'+courtId+'"]').click();
 await ownerPage.locator('#message').getByText('تم تفعيل الملعب',{exact:false}).waitFor({timeout:15000});
 courtState=await readOne('/rest/v1/sports_courts?id=eq.'+courtId+'&select=id,is_active');
 assert.equal(courtState.is_active,true,'court should be re-enabled by owner');

 // Hours upsert/edit/delete/recreate.
 let hourRows=await request('/rest/v1/sports_court_hours?court_id=eq.'+courtId+'&weekday=eq.0&select=id,weekday,opens_at,closes_at',{token:owner.token});
 assert.equal(hourRows.length,1,'Sunday hours fixture should exist');
 await ownerPage.locator('#sportsOpsHours [data-hours-edit="'+hourRows[0].id+'"]').click();
 await ownerPage.locator('#opensAt').fill('01:00');
 await ownerPage.locator('#closesAt').fill('22:30');
 await ownerPage.locator('#hoursForm button[type="submit"]').click();
 await ownerPage.locator('#message').getByText('تم حفظ ساعات العمل.',{exact:false}).waitFor({timeout:15000});
 hourRows=await request('/rest/v1/sports_court_hours?court_id=eq.'+courtId+'&weekday=eq.0&select=id,opens_at,closes_at',{token:owner.token});
 assert.equal(hourRows[0].opens_at.slice(0,5),'01:00');
 assert.equal(hourRows[0].closes_at.slice(0,5),'22:30');
 let saturdayRows=await request('/rest/v1/sports_court_hours?court_id=eq.'+courtId+'&weekday=eq.6&select=id',{token:owner.token});
 assert.equal(saturdayRows.length,1,'Saturday hours fixture should exist');
 ownerPage.once('dialog',dialog=>dialog.accept());
 await ownerPage.locator('#sportsOpsHours [data-hours-delete="'+saturdayRows[0].id+'"]').click();
 await ownerPage.locator('#message').getByText('تم حذف ساعات اليوم.',{exact:false}).waitFor({timeout:15000});
 saturdayRows=await request('/rest/v1/sports_court_hours?court_id=eq.'+courtId+'&weekday=eq.6&select=id',{token:owner.token});
 assert.equal(saturdayRows.length,0,'deleted hours should no longer exist');
 await ownerPage.locator('#hoursCourt').selectOption(courtId);
 await ownerPage.locator('#weekday').selectOption('6');
 await ownerPage.locator('#opensAt').fill('00:00');
 await ownerPage.locator('#closesAt').fill('23:59');
 await ownerPage.locator('#hoursForm button[type="submit"]').click();
 await ownerPage.locator('#message').getByText('تم حفظ ساعات العمل.',{exact:false}).waitFor({timeout:15000});
 saturdayRows=await request('/rest/v1/sports_court_hours?court_id=eq.'+courtId+'&weekday=eq.6&select=id',{token:owner.token});
 assert.equal(saturdayRows.length,1,'owner should be able to restore deleted hours');

 // Price edit and active/inactive lifecycle.
 let priceRows=await request('/rest/v1/sports_court_pricing?court_id=eq.'+courtId+'&weekday=eq.0&duration_minutes=eq.60&select=id,price,is_active',{token:owner.token});
 assert.equal(priceRows.length,1,'Sunday hourly price fixture should exist');
 await answerPrompts(['130'],async()=>{
  await ownerPage.locator('#sportsOpsPrices [data-price-edit="'+priceRows[0].id+'"]').click();
 });
 await ownerPage.locator('#message').getByText('تم تعديل السعر.',{exact:false}).waitFor({timeout:15000});
 priceRows=await request('/rest/v1/sports_court_pricing?court_id=eq.'+courtId+'&weekday=eq.0&duration_minutes=eq.60&select=id,price,is_active',{token:owner.token});
 assert.equal(Number(priceRows[0].price),130);
 await ownerPage.locator('#sportsOpsPrices [data-price-toggle="'+priceRows[0].id+'"]').click();
 await ownerPage.locator('#message').getByText('تم إيقاف السعر',{exact:false}).waitFor({timeout:15000});
 priceRows=await request('/rest/v1/sports_court_pricing?court_id=eq.'+courtId+'&weekday=eq.0&duration_minutes=eq.60&select=id,is_active',{token:owner.token});
 assert.equal(priceRows[0].is_active,false,'price should be disabled by owner');
 await ownerPage.locator('#sportsOpsPrices [data-price-toggle="'+priceRows[0].id+'"]').click();
 await ownerPage.locator('#message').getByText('تم تفعيل السعر',{exact:false}).waitFor({timeout:15000});
 priceRows=await request('/rest/v1/sports_court_pricing?court_id=eq.'+courtId+'&weekday=eq.0&duration_minutes=eq.60&select=id,is_active',{token:owner.token});
 assert.equal(priceRows[0].is_active,true,'price should be re-enabled by owner');

 // Blackout create and delete lifecycle, safely away from the booking date.
 const blackoutStart=new Date(Date.now()+10*24*60*60*1000);blackoutStart.setHours(1,0,0,0);
 const blackoutEnd=new Date(blackoutStart.getTime()+60*60*1000);
 const localInput=d=>new Date(d.getTime()-d.getTimezoneOffset()*60000).toISOString().slice(0,16);
 await ownerPage.locator('#blackoutCourt').selectOption(courtId);
 await ownerPage.locator('#blackoutStart').fill(localInput(blackoutStart));
 await ownerPage.locator('#blackoutEnd').fill(localInput(blackoutEnd));
 await ownerPage.locator('#blackoutReason').fill('Browser acceptance maintenance');
 await ownerPage.locator('#blackoutForm button[type="submit"]').click();
 await ownerPage.locator('#message').getByText('تم إضافة فترة الإغلاق',{exact:false}).waitFor({timeout:15000});
 await ownerPage.locator('#sportsOpsReload').click();
 let blackoutRows=await request('/rest/v1/sports_court_blackouts?court_id=eq.'+courtId+'&reason=eq.Browser%20acceptance%20maintenance&select=id',{token:owner.token});
 assert.equal(blackoutRows.length,1,'owner should create a blackout window');
 ownerPage.once('dialog',dialog=>dialog.accept());
 await ownerPage.locator('#sportsOpsBlackouts [data-blackout-delete="'+blackoutRows[0].id+'"]').click();
 await ownerPage.locator('#message').getByText('تم إلغاء فترة الإغلاق.',{exact:false}).waitFor({timeout:15000});
 blackoutRows=await request('/rest/v1/sports_court_blackouts?court_id=eq.'+courtId+'&reason=eq.Browser%20acceptance%20maintenance&select=id',{token:owner.token});
 assert.equal(blackoutRows.length,0,'owner should remove the disposable blackout');

 // Exercise the owner-facing facility creation form and confirm its saved status.
 await ownerPage.locator('#facilityName').fill(tag+' UI Created Center');
 await ownerPage.locator('#facilityAddress').fill('456 Owner UI Test Street');
 await ownerPage.locator('#facilityCity').fill('Cairo');
 await ownerPage.locator('#facilityForm button[type="submit"]').click();
 await ownerPage.getByText('تم إرسال المركز للمراجعة',{exact:false}).waitFor({timeout:15000});
 await ownerPage.locator('#reloadBookings').click();
 // Recreate the administrator session after the long owner-management sequence so
 // the cross-facility audit assertions do not depend on a stale browser context.
 await adminContext.close();
 adminContext=await browser.newContext({viewport:{width:390,height:844}});
 await adminContext.addInitScript(config=>{window.MAAREF_SUPABASE_CONFIG=config;},{url:apiUrl,anonKey});
 adminPage=await adminContext.newPage();
 adminPage.on('pageerror',e=>errors.push('admin-reopened: '+e.message));
 const reopenedAdminResponse=await adminPage.goto(base+'/sports-owner.html',{waitUntil:'domcontentloaded',timeout:30000});
 assert.equal(reopenedAdminResponse?.status(),200,'sports admin operations page must load');
 await signIn(adminPage,platformAdmin);
 await adminPage.locator('#adminPanel').waitFor({state:'visible',timeout:15000});
 // The platform admin gets a read-only cross-facility booking view; an ordinary owner must not.
 const forbiddenAdminRead=await fetch(apiUrl+'/rest/v1/rpc/sports_admin_list_bookings',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:'{}'});
 assert.ok([401,403].includes(forbiddenAdminRead.status),'non-admin owner must not read the platform-wide booking queue');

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
 await customerPage.locator('#facilityList').getByText(tag+' Edited Sports Center',{exact:false}).waitFor({timeout:15000});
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
 await customerPage.locator('#customerFullName').fill('Browser Test Player');
 await customerPage.locator('#customerPhone').fill('01012345678');
 await customerPage.locator('#sendBooking').click();
 await customerPage.getByText('تم إرسال طلبك',{exact:false}).waitFor({timeout:15000});
 await adminPage.locator('#reloadAdminBookings').click();
 await adminPage.locator('#adminBookingsList').getByText(tag+' Edited Sports Center',{exact:false}).waitFor({timeout:15000});
 await adminPage.locator('#adminBookingsList').getByText(tag+' Edited Court',{exact:false}).waitFor({timeout:15000});
 await adminPage.locator('#adminBookingStatus').selectOption('support_review');
 await adminPage.locator('#applyAdminBookingFilters').click();
 await adminPage.locator('#adminBookingSummary').getByText('عدد الحجوزات: 1',{exact:false}).waitFor({timeout:15000});
 await adminPage.locator('#adminBookingStatus').selectOption('');
 await adminPage.locator('#applyAdminBookingFilters').click();

 await ownerPage.locator('#reloadBookings').click();
 const supportPending=(await request('/rest/v1/sports_bookings?customer_user_id=eq.'+customer.id+'&select=id,status,customer_name,customer_phone&order=created_at.desc&limit=1',{token:serviceKey}))[0];
 assert.equal(supportPending.status,'support_review','new customer booking must enter support review first');
 assert.equal(supportPending.customer_name,'Browser Test Player','booking must store the player's full name');
 assert.equal(supportPending.customer_phone,'01012345678','booking must store the player's contact phone');
 const monitoredRows=await request('/rest/v1/rpc/sports_admin_list_bookings',{method:'POST',token:platformAdmin.token,body:{}});
 const monitoredBooking=monitoredRows.find(row=>row.id===supportPending.id);
 assert.ok(monitoredBooking,'admin monitor should include the new booking');
 assert.equal(monitoredBooking.cash_collected,false,'cash collection must remain pending until the venue records receipt');
 assert.equal(Number(monitoredBooking.commission_rate),0,'Maaref commission must remain zero until the platform admin configures it');

 assert.equal(await ownerPage.locator('#bookingList [data-decision]').count(),0,'venue owner must not receive an unconfirmed customer request');
 const prematureOwnerDecision=await fetch(apiUrl+'/rest/v1/rpc/sports_owner_update_booking',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({p_booking_id:supportPending.id,p_status:'confirmed',p_note:'Must be blocked'})});
 assert.ok(!prematureOwnerDecision.ok,'venue owner must not confirm before support has confirmed the player');
 await adminPage.locator('#reloadSupportQueue').click();
 await adminPage.locator('#supportBookingQueue').getByText('Browser Test Player',{exact:false}).waitFor({timeout:15000});
 await adminPage.locator('#supportBookingQueue').getByText('01012345678',{exact:false}).waitFor({timeout:15000});
 await adminPage.locator('[data-support-confirm="'+supportPending.id+'"]').waitFor({timeout:15000});
 const supportDialogHandler=async dialog=>{if(dialog.type()==='prompt')await dialog.accept('Support confirmed customer details and time');else await dialog.accept();};
 adminPage.on('dialog',supportDialogHandler);
 await adminPage.locator('[data-support-confirm="'+supportPending.id+'"]').click();
 await adminPage.getByText('تم تأكيد اللاعب وتحويل الطلب لمسؤول الملعب',{exact:false}).waitFor({timeout:15000});
 adminPage.off('dialog',supportDialogHandler);
 const forwarded=(await request('/rest/v1/sports_bookings?id=eq.'+supportPending.id+'&select=status,support_confirmed_by',{token:serviceKey}))[0];
 assert.equal(forwarded.status,'owner_confirmation_pending','support confirmation must forward booking to venue');
 assert.equal(forwarded.support_confirmed_by,platformAdmin.id,'support confirmation actor must be audited');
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

 // An in-progress booking must not be recorded as collected before it finishes.
 const inProgressRows=await request('/rest/v1/sports_bookings',{method:'POST',key:serviceKey,token:serviceKey,body:{
  court_id:courtId,customer_user_id:customer.id,starts_at:new Date(Date.now()-30*60*1000).toISOString(),
  ends_at:new Date(Date.now()+30*60*1000).toISOString(),amount:125,currency:'EGP',status:'confirmed'
 },prefer:'return=representation'});
 const earlyCollection=await fetch(apiUrl+'/rest/v1/rpc/sports_owner_record_booking_collection',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({p_booking_id:inProgressRows[0].id,p_note:'Must wait until booking ends'})});
 assert.ok(!earlyCollection.ok,'cash collection must be blocked while a booking is still in progress');
 await request('/rest/v1/sports_bookings?id=eq.'+inProgressRows[0].id,{method:'PATCH',key:serviceKey,token:serviceKey,body:{status:'cancelled'},prefer:'return=minimal'});

// Exercise venue cash collection on a separate completed disposable booking.
 await request('/rest/v1/rpc/sports_admin_set_facility_commission_rate',{method:'POST',token:platformAdmin.token,body:{p_facility_id:facilityId,p_rate:10}});
 await request('/rest/v1/sports_bookings',{method:'POST',key:serviceKey,token:serviceKey,body:{
  court_id:courtId,customer_user_id:customer.id,starts_at:new Date(Date.now()-2*60*60*1000).toISOString(),
  ends_at:new Date(Date.now()-60*60*1000).toISOString(),amount:125,currency:'EGP',status:'completed'
 },prefer:'return=representation'});
 await ownerPage.locator('#reloadBookings').click();
 const cashButton=ownerPage.getByRole('button',{name:'تأكيد استلام قيمة الحجز نقدًا'}).last();
 await cashButton.waitFor({timeout:15000});
 ownerPage.once('dialog',dialog=>dialog.accept());
 await cashButton.click();
 await ownerPage.getByText('تم تسجيل التحصيل النقدي',{exact:false}).waitFor({timeout:15000});
 const duplicateCollection=await fetch(apiUrl+'/rest/v1/rpc/sports_owner_record_booking_collection',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({p_booking_id:(await request('/rest/v1/sports_bookings?customer_user_id=eq.'+customer.id+'&status=eq.completed&select=id&order=created_at.desc&limit=1',{token:serviceKey}))[0].id,p_note:'Duplicate test'})});
 assert.ok(!duplicateCollection.ok,'duplicate cash collection for one booking must be rejected');
 const collectionRows=await request('/rest/v1/rpc/sports_admin_list_commission_accounts',{method:'POST',token:platformAdmin.token,body:{}});
 const account=collectionRows.find(x=>x.facility_id===facilityId);
 assert.equal(Number(account.commission_rate),10);
 assert.equal(Number(account.gross_collected),125);
 assert.equal(Number(account.commission_due),12.5);
 const deniedRate=await fetch(apiUrl+'/rest/v1/rpc/sports_admin_set_facility_commission_rate',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({p_facility_id:facilityId,p_rate:15})});
 assert.ok([401,403].includes(deniedRate.status),'facility owner must not change Maaref commission rate');
 const settlementKey=randomUUID();
 await request('/rest/v1/rpc/sports_admin_record_commission_settlement',{method:'POST',token:platformAdmin.token,body:{
  p_facility_id:facilityId,p_amount:5,p_idempotency_key:settlementKey,p_reference:'browser-test',p_note:'Disposable acceptance'
 }});
 const duplicateSettlement=await fetch(apiUrl+'/rest/v1/rpc/sports_admin_record_commission_settlement',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+platformAdmin.token,'Content-Type':'application/json'},body:JSON.stringify({
  p_facility_id:facilityId,p_amount:5,p_idempotency_key:settlementKey,p_reference:'browser-test',p_note:'Duplicate'
 })});
 assert.ok(!duplicateSettlement.ok,'duplicate settlement idempotency key must be rejected');
 const settledAccounts=await request('/rest/v1/rpc/sports_admin_list_commission_accounts',{method:'POST',token:platformAdmin.token,body:{}});
 const settled=settledAccounts.find(x=>x.facility_id===facilityId);
 assert.equal(Number(settled.commission_received),5);
 assert.equal(Number(settled.outstanding),7.5);
 const overSettlement=await fetch(apiUrl+'/rest/v1/rpc/sports_admin_record_commission_settlement',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+platformAdmin.token,'Content-Type':'application/json'},body:JSON.stringify({
  p_facility_id:facilityId,p_amount:8,p_idempotency_key:randomUUID(),p_reference:'overdue-test',p_note:'Must be rejected'
 })});
 assert.ok(!overSettlement.ok,'settlement greater than the outstanding balance must be rejected');
 await adminPage.locator('#reloadAdminCommission').click();
 await adminPage.locator('#adminCommissionList').getByText('7.50',{exact:false}).waitFor({timeout:15000});

 // Separate fail-closed sports community: competition, captain, QR join, roster and results.
 await request('/rest/v1/platform_feature_controls?feature_key=eq.sports_community',{method:'PATCH',key:serviceKey,token:serviceKey,body:{enabled:true},prefer:'return=minimal'});
 const competitionId=await request('/rest/v1/rpc/sports_admin_create_competition',{method:'POST',token:platformAdmin.token,body:{
  p_title:tag+' Community Cup',p_description:'Disposable browser acceptance',p_sport_type:'football',p_format:'league',
  p_city:'Cairo',p_venue_name:'Test venue',p_starts_at:new Date(Date.now()+48*60*60*1000).toISOString(),
  p_ends_at:new Date(Date.now()+7*24*60*60*1000).toISOString(),p_team_size:2,p_max_teams:8,p_open:true
 }});
 const teamA=await request('/rest/v1/rpc/sports_team_create',{method:'POST',token:owner.token,body:{p_competition_id:competitionId,p_team_name:tag+' Team A'}});
 assert.equal(teamA.length,1,'captain should create a team and receive a QR invitation token');
 await request('/rest/v1/rpc/sports_team_join_by_qr',{method:'POST',token:customer.token,body:{p_invite_code:teamA[0].invite_code}});
 const roster=await request('/rest/v1/rpc/sports_community_list_team',{method:'POST',token:owner.token,body:{p_team_id:teamA[0].team_id}});
 assert.equal(roster.length,2,'captain should see both roster members');
 const duplicateJoin=await fetch(apiUrl+'/rest/v1/rpc/sports_team_join_by_qr',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+customer.token,'Content-Type':'application/json'},body:JSON.stringify({p_invite_code:teamA[0].invite_code})});
 assert.ok(!duplicateJoin.ok,'duplicate QR join must be rejected');
 const teamB=await request('/rest/v1/rpc/sports_team_create',{method:'POST',token:platformAdmin.token,body:{p_competition_id:competitionId,p_team_name:tag+' Team B'}});
 const matchId=await request('/rest/v1/rpc/sports_admin_create_match',{method:'POST',token:platformAdmin.token,body:{
  p_competition_id:competitionId,p_home_team_id:teamA[0].team_id,p_away_team_id:teamB[0].team_id,
  p_starts_at:new Date(Date.now()+72*60*60*1000).toISOString(),p_venue_name:'Test venue'
 }});
 await request('/rest/v1/rpc/sports_admin_set_match_result',{method:'POST',token:platformAdmin.token,body:{p_match_id:matchId,p_status:'completed',p_home_score:2,p_away_score:1}});
 const matches=await request('/rest/v1/rpc/sports_community_list_matches',{method:'POST',token:owner.token,body:{p_competition_id:competitionId}});
 assert.equal(matches[0].status,'completed');
 assert.equal(matches[0].home_score,2);
 const standings=await request('/rest/v1/rpc/sports_community_standings',{method:'POST',token:owner.token,body:{p_competition_id:competitionId}});
 assert.equal(standings[0].team_id,teamA[0].team_id,'winner should lead the league table');
 assert.equal(Number(standings[0].points),3,'win should award three points');
 await request('/rest/v1/rpc/sports_team_remove_member',{method:'POST',token:owner.token,body:{p_team_id:teamA[0].team_id,p_user_id:customer.id}});
 const updatedRoster=await request('/rest/v1/rpc/sports_community_list_team',{method:'POST',token:owner.token,body:{p_team_id:teamA[0].team_id}});
 assert.equal(updatedRoster.length,1,'captain should be able to remove a player from the roster');
 const nonAdminCompetition=await fetch(apiUrl+'/rest/v1/rpc/sports_admin_create_competition',{method:'POST',headers:{apikey:anonKey,Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({
  p_title:'Forbidden competition',p_description:'',p_sport_type:'football',p_format:'league',p_city:'Cairo',p_venue_name:'',
  p_starts_at:new Date(Date.now()+48*60*60*1000).toISOString(),p_ends_at:null,p_team_size:5,p_max_teams:8,p_open:true
 })});
 assert.ok([401,403].includes(nonAdminCompetition.status),'facility owner must not create platform competitions');

 assert.deepEqual(errors,[],`sports browser runtime errors: ${errors.join('; ')}`);
 await ownerPage.screenshot({path:'artifacts/sports-owner-browser.png',fullPage:true});
 await customerPage.screenshot({path:'artifacts/sports-customer-browser.png',fullPage:true});
 console.log(JSON.stringify({result:'PASS',mode:'disposable-local-supabase-only',ownerWorkspace:'PASS',ownerFacilityCreate:'PASS',customerBooking:'PASS',ownerApproval:'PASS',customerCancellation:'PASS',runtimeErrors:errors.length},null,2));
 await customerContext.close();await ownerContext.close();
}finally{
 await browser.close();
 await request('/rest/v1/platform_feature_controls?feature_key=eq.sports_bookings',{method:'PATCH',key:serviceKey,token:serviceKey,body:{enabled:false},prefer:'return=minimal'});
 await request('/rest/v1/platform_feature_controls?feature_key=eq.sports_community',{method:'PATCH',key:serviceKey,token:serviceKey,body:{enabled:false},prefer:'return=minimal'});
}
