import { chromium } from 'playwright';
import assert from 'node:assert/strict';
const browser=await chromium.launch({headless:true});
const state={
 session:{user:{id:'admin-test'}},
 routes:[
  {id:'return',route_name:'العبور الجديدة إلى الشباب',route_group_name:'خط الشباب',service_area:'العبور الجديدة',direction:'return',paired_route_id:'outbound',is_active:true,fare_rule_id:'fare-return'},
  {id:'outbound',route_name:'الشباب إلى العبور الجديدة',route_group_name:'خط الشباب',service_area:'العبور الجديدة',direction:'outbound',paired_route_id:'return',is_active:false,fare_rule_id:'fare-out'}
 ],
 stops:[
  {id:'r1',route_id:'return',stop_order:1,stop_type:'both',expected_minutes_from_start:0,is_active:true},
  {id:'r2',route_id:'return',stop_order:2,stop_type:'both',expected_minutes_from_start:15,is_active:true},
  {id:'r3',route_id:'return',stop_order:3,stop_type:'both',expected_minutes_from_start:30,is_active:true}
 ],
 fares:[
  {route_id:'return',from_stop_id:'r1',to_stop_id:'r2',fare_per_seat:10},
  {route_id:'return',from_stop_id:'r1',to_stop_id:'r3',fare_per_seat:20},
  {route_id:'return',from_stop_id:'r2',to_stop_id:'r3',fare_per_seat:10}
 ],
 rules:[{id:'fare-return',is_active:true}],rpcCalls:[]
};
const page=await browser.newPage({viewport:{width:390,height:844}});
const errors=[];page.on('pageerror',e=>errors.push(e.message));
await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2',route=>route.fulfill({status:200,contentType:'application/javascript',body:`
(()=>{const state=window.__busAdminState;
const builder=table=>{const q={select:()=>q,in:()=>q,eq:()=>q,order:()=>q,maybeSingle:async()=>({data:null,error:null}),then:(resolve,reject)=>Promise.resolve({data:table==='bus_routes'?state.routes:table==='bus_route_stops'?state.stops:table==='bus_route_segment_fares'?state.fares:table==='bus_fare_rules'?state.rules:[],error:null,count:0}).then(resolve,reject)};return q};
const channel={on(){return channel},subscribe(){return channel}};
window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:state.session},error:null}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}}),signOut:async()=>({error:null})},rpc:async(name,args={})=>{state.rpcCalls.push({name,args});if(name==='admin_check_platform_permission')return{data:true,error:null};if(name==='bus_admin_list_drivers'||name==='bus_admin_list_cases'||name==='admin_list_bus_support_threads'||name==='bus_admin_list_fare_rules')return{data:name==='bus_admin_list_fare_rules'?state.rules:[],error:null};if(name==='bus_admin_wallet_overview')return{data:{drivers:[],commission_percent:null},error:null};return{data:[],error:null}},from:table=>builder(table),channel:()=>channel,removeChannel:()=>{}})};
})();`}));
await page.addInitScript(s=>window.__busAdminState=s,state);
await page.route('https://unpkg.com/leaflet@1.9.4/dist/leaflet.css',r=>r.fulfill({status:200,contentType:'text/css',body:''}));
await page.route('https://unpkg.com/leaflet@1.9.4/dist/leaflet.js',r=>r.fulfill({status:200,contentType:'application/javascript',body:`
const layer=()=>({addTo(){return this},bindPopup(){return this},remove(){return this}});
window.L={Marker:class{},map:()=>({setView(){return this},eachLayer(){},removeLayer(){},invalidateSize(){}}),tileLayer:()=>layer(),marker:()=>layer()};
`}));
await page.goto('http://127.0.0.1:4173/bus-admin.html');
await page.waitForFunction(()=>document.querySelector('#dashboard')?.classList.contains('hidden')===false);
await page.waitForFunction(()=>document.querySelector('#busReadinessBadge')?.textContent==='نواقص تمنع اعتماد التشغيل');
assert.match(await page.locator('#busReadinessItems').innerText(),/اكتمال الربط المتبادل داخل مجموعات الذهاب والعودة/);
await page.evaluate(()=>{
 const s=window.__busAdminState;
 s.routes.find(r=>r.id==='outbound').is_active=true;
 s.rules.push({id:'fare-out',is_active:true});
 s.stops.push(
  {id:'o1',route_id:'outbound',stop_order:1,stop_type:'both',expected_minutes_from_start:0,is_active:true},
  {id:'o2',route_id:'outbound',stop_order:2,stop_type:'both',expected_minutes_from_start:20,is_active:true}
 );
 s.fares.push({route_id:'outbound',from_stop_id:'o1',to_stop_id:'o2',fare_per_seat:12});
});
await page.locator('#refresh').click();
await page.waitForFunction(()=>document.querySelector('#busReadinessBadge')?.textContent==='البيانات الأساسية مكتملة');

// A third active route with complete stops/fares but no reciprocal return
// must prevent the overall readiness badge from turning green.
await page.evaluate(()=>{
 const s=window.__busAdminState;
 s.routes.push({id:'orphan',route_name:'خط نشط بلا عودة',route_group_name:'خط الشباب',service_area:'العبور الجديدة',direction:'outbound',paired_route_id:null,is_active:true,fare_rule_id:'fare-orphan'});
 s.rules.push({id:'fare-orphan',is_active:true});
 s.stops.push(
  {id:'x1',route_id:'orphan',stop_order:1,stop_type:'both',expected_minutes_from_start:0,is_active:true},
  {id:'x2',route_id:'orphan',stop_order:2,stop_type:'both',expected_minutes_from_start:15,is_active:true}
 );
 s.fares.push({route_id:'orphan',from_stop_id:'x1',to_stop_id:'x2',fare_per_seat:9});
});
await page.locator('#refresh').click();
await page.waitForFunction(()=>document.querySelector('#busReadinessBadge')?.textContent==='نواقص تمنع اعتماد التشغيل');
assert.match(await page.locator('#busReadinessItems').innerText(),/خط نشط بلا عودة/);
assert.match(await page.locator('#busReadinessItems').innerText(),/مجموعة الذهاب والعودة تحتوي اتجاهًا مقابلًا دون ربط متبادل/);

// A separate one-way route is allowed when it is not part of a round-trip group.
await page.evaluate(()=>{
 const s=window.__busAdminState;
 s.routes=s.routes.filter(r=>r.id!=='orphan');
 s.stops=s.stops.filter(x=>x.route_id!=='orphan');
 s.fares=s.fares.filter(x=>x.route_id!=='orphan');
 s.rules=s.rules.filter(x=>x.id!=='fare-orphan');
 s.routes.push({id:'oneway',route_name:'خط اتجاه واحد',route_group_name:'خدمة اتجاه واحد',service_area:'العبور الجديدة',direction:'outbound',paired_route_id:null,is_active:true,fare_rule_id:'fare-oneway'});
 s.rules.push({id:'fare-oneway',is_active:true});
 s.stops.push(
  {id:'w1',route_id:'oneway',stop_order:1,stop_type:'both',expected_minutes_from_start:0,is_active:true},
  {id:'w2',route_id:'oneway',stop_order:2,stop_type:'both',expected_minutes_from_start:10,is_active:true}
 );
 s.fares.push({route_id:'oneway',from_stop_id:'w1',to_stop_id:'w2',fare_per_seat:8});
});
await page.locator('#refresh').click();
await page.waitForFunction(()=>document.querySelector('#busReadinessBadge')?.textContent==='البيانات الأساسية مكتملة');
assert.deepEqual(errors,[]);
await browser.close();
console.log('Bus admin route readiness browser tests passed.');
