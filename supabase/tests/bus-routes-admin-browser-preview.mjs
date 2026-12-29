import { chromium } from 'playwright';
import assert from 'node:assert/strict';
const browser = await chromium.launch({ headless: true });
const state = { session:null, listener:null, manage:true, routes:[
{id:'route-youth-out',fare_rule_id:'fare-youth-out',service_area:'العبور الجديدة',route_name:'الشباب إلى العبور الجديدة',route_group_name:'خط الشباب',direction:'outbound',paired_route_id:'route-youth-back',is_active:false,description:''},
{id:'route-youth-back',fare_rule_id:'fare-youth-back',service_area:'العبور الجديدة',route_name:'العبور الجديدة إلى الشباب',route_group_name:'خط الشباب',direction:'return',paired_route_id:'route-youth-out',is_active:false,description:''}
], rpcCalls:[] };
const fares=[{"id":"fare-youth-out","service_area":"العبور الجديدة","vehicle_type":"ميكروباص","route_label":"الشباب ذهاب","fare_per_seat":20,"booking_fee":0},{"id":"fare-youth-back","service_area":"العبور الجديدة","vehicle_type":"ميكروباص","route_label":"الشباب عودة","fare_per_seat":20,"booking_fee":0},{"id":"fare-new","service_area":"العبور الجديدة","vehicle_type":"أتوبيس","route_label":"خط جديد","fare_per_seat":25,"booking_fee":0}];
const page=await browser.newPage({viewport:{width:390,height:844}});
const errors=[];page.on('pageerror',e=>errors.push(e.message));
await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2',route=>route.fulfill({status:200,contentType:'application/javascript',body:`
(()=>{const state=window.__busTestState;const fares=window.__busFareRules;
const builder=table=>{const filters={};const q={select:()=>q,eq:(k,v)=>{filters[k]=v;return q},order:()=>q,then:(resolve,reject)=>{let data=table==='bus_routes'?state.routes:[];if(filters.route_id)data=data.filter(x=>x.route_id===filters.route_id);return Promise.resolve({data,error:null}).then(resolve,reject)}};return q};
window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:state.session},error:null}),onAuthStateChange:(_,cb)=>{state.listener=cb;return{data:{subscription:{unsubscribe(){}}}}},signInWithPassword:async()=>{state.session={user:{id:'admin-test'}};state.listener?.('SIGNED_IN',state.session);return{data:{user:state.session.user},error:null}},signOut:async()=>{state.session=null;state.listener?.('SIGNED_OUT',null);return{error:null}}},
rpc:async(name,args={})=>{state.rpcCalls.push({name,args});if(name==='admin_check_platform_permission')return{data:args.p_permission==='transport.read'||state.manage,error:null};if(name==='bus_admin_list_fare_rules')return{data:fares,error:null};if(name==='bus_admin_save_route'){const fare=fares.find(x=>x.id===args.p_fare_rule_id);const id='route-created';state.routes.push({id,fare_rule_id:args.p_fare_rule_id,service_area:fare.service_area,route_name:args.p_route_name,route_group_name:args.p_route_name,direction:'outbound',paired_route_id:null,is_active:true,description:args.p_description||''});return{data:id,error:null}}if(name==='bus_admin_set_route_direction'){const r=state.routes.find(x=>x.id===args.p_route_id);if(r)Object.assign(r,{route_group_name:args.p_route_group_name,direction:args.p_direction,paired_route_id:args.p_paired_route_id});return{data:true,error:null}}return{data:true,error:null}},from:table=>builder(table)})}})();
`}));
await page.addInitScript(s=>{window.__busTestState=s;window.__busFareRules=[{"id":"fare-youth-out","service_area":"العبور الجديدة","vehicle_type":"ميكروباص","route_label":"الشباب ذهاب","fare_per_seat":20,"booking_fee":0},{"id":"fare-youth-back","service_area":"العبور الجديدة","vehicle_type":"ميكروباص","route_label":"الشباب عودة","fare_per_seat":20,"booking_fee":0},{"id":"fare-new","service_area":"العبور الجديدة","vehicle_type":"أتوبيس","route_label":"خط جديد","fare_per_seat":25,"booking_fee":0}]},state);
await page.route('https://unpkg.com/leaflet@1.9.4/dist/leaflet.css',r=>r.fulfill({status:200,contentType:'text/css',body:''}));
await page.route('https://unpkg.com/leaflet@1.9.4/dist/leaflet.js',r=>r.fulfill({status:200,contentType:'application/javascript',body:`
const layer=()=>({addTo(){return this},bindPopup(){return this},openPopup(){return this},remove(){return this}});
window.L={map:()=>({setView(){return this},on(){return this},eachLayer(){},invalidateSize(){}}),tileLayer:()=>layer(),marker:()=>layer(),polyline:()=>layer()};
`}));
await page.goto('http://127.0.0.1:4173/bus-routes-admin.html');
assert.equal(await page.locator('#dashboard').isHidden(),true);
await page.locator('#password').fill('mock-password');await page.locator('#login button[type=submit]').click();
await page.waitForFunction(()=>document.querySelector('#dashboard')?.classList.contains('hidden')===false);
await page.waitForFunction(()=>document.querySelectorAll('#routeSelect option').length===3);
await page.locator('#routeSelect').selectOption('route-youth-out');
await page.waitForFunction(()=>document.querySelector('#routeName')?.value==='الشباب إلى العبور الجديدة');
assert.equal(await page.locator('#routeDirection').inputValue(),'outbound');
assert.equal(await page.locator('#pairedRoute').inputValue(),'route-youth-back');
await page.locator('#newRoute').click();
await page.waitForFunction(()=>document.querySelector('#fareRule option')?.textContent.includes('اختر تعريفة غير مستخدمة'));
assert.equal(await page.locator('#fareRule option').count(),2);
assert.equal(await page.locator('#fareRule option').nth(1).getAttribute('value'),'fare-new');
await page.locator('#routeName').fill('خط تجريبي جديد');await page.locator('#routeGroupName').fill('خط تجريبي جديد');await page.locator('#fareRule').selectOption('fare-new');await page.locator('#saveRoute').click();
await page.waitForFunction(()=>document.querySelector('#routeSelect option')?.textContent.includes('خط تجريبي جديد'));
assert.ok(await page.evaluate(()=>window.__busTestState.rpcCalls.some(x=>x.name==='bus_admin_save_route')));
assert.ok(await page.evaluate(()=>window.__busTestState.rpcCalls.some(x=>x.name==='bus_admin_set_route_direction')));
assert.deepEqual(errors,[]);
await page.reload();await page.evaluate(()=>{window.__busTestState.manage=false});await page.locator('#password').fill('mock-password');await page.locator('#login button[type=submit]').click();
await page.waitForFunction(()=>document.querySelector('#dashboard')?.classList.contains('hidden')===false);
assert.equal(await page.locator('#saveRoute').isDisabled(),true);
assert.equal(await page.locator('#newRoute').isDisabled(),true);
await browser.close();console.log('Bus route admin mobile browser tests passed.');
