import { chromium } from 'playwright';
import assert from 'node:assert/strict';
const browser = await chromium.launch({ headless: true });
const state = { session:null, listener:null, manage:true, routes:[
{id:'route-youth-out',fare_rule_id:'fare-youth-out',service_area:'العبور الجديدة',route_name:'الشباب إلى العبور الجديدة',route_group_name:'خط الشباب',direction:'outbound',paired_route_id:'route-youth-back',is_active:false,description:''},
{id:'route-youth-back',fare_rule_id:'fare-youth-back',service_area:'العبور الجديدة',route_name:'العبور الجديدة إلى الشباب',route_group_name:'خط الشباب',direction:'return',paired_route_id:'route-youth-out',is_active:true,description:''}
], stops:[], segmentFares:[], rpcCalls:[] };
const fares=[{"id":"fare-youth-out","service_area":"العبور الجديدة","vehicle_type":"ميكروباص","route_label":"الشباب ذهاب","fare_per_seat":20,"booking_fee":0},{"id":"fare-youth-back","service_area":"العبور الجديدة","vehicle_type":"ميكروباص","route_label":"الشباب عودة","fare_per_seat":20,"booking_fee":0},{"id":"fare-new","service_area":"العبور الجديدة","vehicle_type":"أتوبيس","route_label":"خط جديد","fare_per_seat":25,"booking_fee":0}];
const page=await browser.newPage({viewport:{width:390,height:844}});
const errors=[];page.on('pageerror',e=>errors.push(e.message));
await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2',route=>route.fulfill({status:200,contentType:'application/javascript',body:`
(()=>{const state=window.__busTestState;const fares=window.__busFareRules;
const builder=table=>{const filters={};const q={select:()=>q,eq:(k,v)=>{filters[k]=v;return q},order:()=>q,then:(resolve,reject)=>{let data=table==='bus_routes'?state.routes:table==='bus_route_stops'?state.stops:table==='bus_route_segment_fares'?state.segmentFares:[];if(filters.route_id)data=data.filter(x=>x.route_id===filters.route_id);return Promise.resolve({data,error:null}).then(resolve,reject)}};return q};
window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:state.session},error:null}),onAuthStateChange:(_,cb)=>{state.listener=cb;return{data:{subscription:{unsubscribe(){}}}}},signInWithPassword:async()=>{state.session={user:{id:'admin-test'}};state.listener?.('SIGNED_IN',state.session);return{data:{user:state.session.user},error:null}},signOut:async()=>{state.session=null;state.listener?.('SIGNED_OUT',null);return{error:null}}},
rpc:async(name,args={})=>{state.rpcCalls.push({name,args});if(name==='admin_check_platform_permission')return{data:args.p_permission==='transport.read'||state.manage,error:null};if(name==='bus_admin_list_fare_rules')return{data:fares,error:null};if(name==='bus_admin_save_route'){const fare=fares.find(x=>x.id===args.p_fare_rule_id);const id='route-created';state.routes.push({id,fare_rule_id:args.p_fare_rule_id,service_area:fare.service_area,route_name:args.p_route_name,route_group_name:args.p_route_name,direction:'outbound',paired_route_id:null,is_active:false,description:args.p_description||''});return{data:id,error:null}}if(name==='bus_admin_set_route_direction'){const r=state.routes.find(x=>x.id===args.p_route_id);if(r)Object.assign(r,{route_group_name:args.p_route_group_name,direction:args.p_direction,paired_route_id:args.p_paired_route_id});return{data:true,error:null}}if(name==='bus_admin_save_route_stop'){state.stops.push({id:'stop-'+(state.stops.length+1),route_id:args.p_route_id,stop_order:args.p_stop_order,stop_name:args.p_stop_name,district_name:args.p_district_name,stop_type:args.p_stop_type,lat:args.p_lat,lng:args.p_lng,expected_minutes_from_start:args.p_expected_minutes,is_active:true});return{data:true,error:null}}if(name==='bus_admin_save_segment_fare'){state.segmentFares.push({id:'fare-segment-'+(state.segmentFares.length+1),route_id:args.p_route_id,from_stop_id:args.p_from_stop_id,to_stop_id:args.p_to_stop_id,fare_per_seat:args.p_fare_per_seat});return{data:true,error:null}}if(name==='bus_admin_delete_route_stop'){const s=state.stops.find(x=>x.id===args.p_stop_id);if(s)s.is_active=false;return{data:true,error:null}}if(name==='bus_admin_set_route_active'){const r=state.routes.find(x=>x.id===args.p_route_id);if(!r)return{data:null,error:{message:'route missing'}};if(args.p_is_active){const ss=state.stops.filter(x=>x.route_id===r.id&&x.is_active).sort((a,b)=>a.stop_order-b.stop_order);if(ss.length<2)return{data:null,error:{message:'أضف محطتين فعالتين على الأقل قبل التفعيل'}};const missing=ss.slice(0,-1).some((a,i)=>!state.segmentFares.some(f=>f.route_id===r.id&&f.from_stop_id===a.id&&f.to_stop_id===ss[i+1].id&&f.fare_per_seat>0));if(missing)return{data:null,error:{message:'توجد رحلة بين محطتي ركوب ونزول بدون سعر معتمد'}};r.is_active=true}else r.is_active=false;return{data:true,error:null}}return{data:true,error:null}},from:table=>builder(table)})}})();
`}));
await page.addInitScript(s=>{window.__busTestState=s;window.__busFareRules=[{"id":"fare-youth-out","service_area":"العبور الجديدة","vehicle_type":"ميكروباص","route_label":"الشباب ذهاب","fare_per_seat":20,"booking_fee":0},{"id":"fare-youth-back","service_area":"العبور الجديدة","vehicle_type":"ميكروباص","route_label":"الشباب عودة","fare_per_seat":20,"booking_fee":0},{"id":"fare-new","service_area":"العبور الجديدة","vehicle_type":"أتوبيس","route_label":"خط جديد","fare_per_seat":25,"booking_fee":0}]},state);
await page.route('https://unpkg.com/leaflet@1.9.4/dist/leaflet.css',r=>r.fulfill({status:200,contentType:'text/css',body:''}));
await page.route('https://unpkg.com/leaflet@1.9.4/dist/leaflet.js',r=>r.fulfill({status:200,contentType:'application/javascript',body:`
const layer=()=>({addTo(){return this},bindPopup(){return this},openPopup(){return this},remove(){return this}});
window.L={map:()=>({setView(){return this},on(){return this},eachLayer(){},invalidateSize(){}}),tileLayer:()=>layer(),marker:()=>layer(),polyline:()=>layer()};
`}));
await page.goto('http://127.0.0.1:4173/bus-routes-admin.html');
assert.equal(await page.locator('#dashboard').isHidden(),true);
await page.locator('#password').fill('mock-password');await page.locator('#login button').click();
await page.waitForFunction(()=>document.querySelector('#dashboard')?.classList.contains('hidden')===false);
await page.waitForFunction(()=>document.querySelectorAll('#routeSelect option').length===3);
await page.locator('#routeSelect').selectOption('route-youth-back');
await page.waitForFunction(()=>document.querySelector('#routeName')?.value==='العبور الجديدة إلى الشباب');
assert.equal(await page.locator('#saveStop').isDisabled(),true,'active routes must lock stop editing');
assert.equal(await page.locator('#saveSegmentFare').isDisabled(),true,'active routes must lock segment fare editing');
await page.locator('#routeSelect').selectOption('route-youth-out');
await page.waitForFunction(()=>document.querySelector('#routeName')?.value==='الشباب إلى العبور الجديدة');
assert.equal(await page.locator('#routeDirection').inputValue(),'outbound');
assert.equal(await page.locator('#pairedRoute').inputValue(),'route-youth-back');
await page.locator('#newRoute').click();
await page.waitForFunction(()=>document.querySelectorAll('#fareRule option').length===2);
assert.equal(await page.locator('#fareRule option').count(),2);
assert.equal(await page.locator('#fareRule option').nth(1).getAttribute('value'),'fare-new');
await page.locator('#routeName').fill('خط تجريبي جديد');await page.locator('#routeGroupName').fill('خط تجريبي جديد');await page.locator('#fareRule').selectOption('fare-new');await page.locator('#saveRoute').click();
await page.waitForFunction(()=>Array.from(document.querySelectorAll('#routeSelect option')).some(o=>o.textContent.includes('خط تجريبي جديد')));
assert.equal(await page.evaluate(()=>window.__busTestState.routes.find(x=>x.id==='route-created').is_active),false,'new routes must remain inactive until reviewed and activated');
assert.ok(await page.evaluate(()=>window.__busTestState.rpcCalls.some(x=>x.name==='bus_admin_save_route')));
assert.ok(await page.evaluate(()=>window.__busTestState.rpcCalls.some(x=>x.name==='bus_admin_set_route_direction')));
await page.locator('#stopName').fill('بوابة الشباب');
await page.locator('#districtName').fill('منطقة الشباب');
await page.locator('#stopLat').fill('30.2001');
await page.locator('#stopLng').fill('31.4801');
await page.locator('#stopMinutes').fill('0');
await page.locator('#saveStop').click();
await page.waitForFunction(()=>document.querySelectorAll('#stops article').length===1);
await page.locator('#stopName').fill('مدخل العبور الجديدة');
await page.locator('#districtName').fill('العبور الجديدة');
await page.locator('#stopLat').fill('30.2101');
await page.locator('#stopLng').fill('31.4901');
await page.locator('#stopMinutes').fill('20');
await page.locator('#saveStop').click();
await page.waitForFunction(()=>document.querySelectorAll('#stops article').length===2);
await page.locator('#toggleRoute').click();
await page.waitForFunction(()=>document.querySelector('#routeStatus').textContent.includes('بدون سعر معتمد'));
assert.equal(await page.evaluate(()=>window.__busTestState.routes.find(x=>x.id==='route-created').is_active),false,'route activation must fail when a required segment fare is missing');
await page.locator('#fareFrom').selectOption({index:1});
await page.locator('#fareTo').selectOption({index:2});
await page.locator('#segmentFare').fill('18');
await page.locator('#saveSegmentFare').click();
await page.waitForFunction(()=>document.querySelector('#segmentFares').textContent.includes('18.00'));
assert.ok(await page.evaluate(()=>window.__busTestState.rpcCalls.some(x=>x.name==='bus_admin_save_route_stop')));
assert.ok(await page.evaluate(()=>window.__busTestState.rpcCalls.some(x=>x.name==='bus_admin_save_segment_fare')));
await page.locator('#toggleRoute').click();
await page.waitForFunction(()=>window.__busTestState.routes.find(x=>x.id==='route-created')?.is_active===true);
assert.equal(await page.locator('#saveStop').isDisabled(),true,'activated routes must lock stop editing');
assert.equal(await page.locator('#saveSegmentFare').isDisabled(),true,'activated routes must lock fare editing');
assert.deepEqual(errors,[]);
await page.reload();await page.evaluate(()=>{window.__busTestState.manage=false});await page.locator('#password').fill('mock-password');await page.locator('#login button').click();
await page.waitForFunction(()=>document.querySelector('#dashboard')?.classList.contains('hidden')===false);
assert.equal(await page.locator('#saveRoute').isDisabled(),true);
assert.equal(await page.locator('#newRoute').isDisabled(),true);
assert.equal(await page.locator('#routeSelect').isDisabled(),false,'read-only admins must still browse routes');
await page.locator('#routeSelect').selectOption('route-youth-out');
await page.waitForFunction(()=>document.querySelector('#routeName')?.value==='الشباب إلى العبور الجديدة');
assert.equal(await page.locator('#refresh').isDisabled(),false,'read-only admins must be able to refresh route data');

// Exercise responsive layout at narrow phones, common phones, tablets and desktop.
for (const width of [320, 360, 390, 768, 1024, 1280]) {
  await page.setViewportSize({ width, height: 900 });
  await page.waitForTimeout(50);
  const dimensions = await page.evaluate(() => ({
    viewport: document.documentElement.clientWidth,
    content: document.documentElement.scrollWidth,
    dashboardVisible: !document.querySelector('#dashboard')?.classList.contains('hidden'),
    routeSelectorVisible: !!document.querySelector('#routeSelect') && getComputedStyle(document.querySelector('#routeSelect')).display !== 'none'
  }));
  assert.ok(dimensions.dashboardVisible, `dashboard must remain visible at ${width}px`);
  assert.ok(dimensions.routeSelectorVisible, `route selector must remain available at ${width}px`);
  assert.ok(dimensions.content <= dimensions.viewport, `horizontal overflow at ${width}px: ${JSON.stringify(dimensions)}`);
}
await browser.close();console.log('Bus route admin mobile and responsive browser tests passed.');
