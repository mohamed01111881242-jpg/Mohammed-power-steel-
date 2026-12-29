import { chromium } from 'playwright';
import assert from 'node:assert/strict';

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
const errors = [];
page.on('pageerror', error => errors.push(error.message));

await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => route.fulfill({
  status: 200,
  contentType: 'application/javascript',
  body: `
    (() => {
      const now = Date.now();
      const iso = ms => new Date(ms).toISOString();
      const state = {
        filters: [],
        trips: [
          { id:'fresh', opened_at:iso(now-5*60*1000), status:'open', boarding_closed_at:null, driver_name:'سائق رحلة حديثة', vehicle_type:'ميكروباص', plate_number:'م ع ر 123', service_area:'العبور الجديدة', total_seats:7, available_seats:6, route_label:'خط اختبار حديث', fare_per_seat:10, booking_fee:0, current_lat:null, current_lng:null },
          { id:'stale', opened_at:iso(now-25*60*60*1000), status:'open', boarding_closed_at:null, driver_name:'سائق رحلة قديمة', vehicle_type:'ميكروباص', plate_number:'م ع ر 456', service_area:'العبور الجديدة', total_seats:7, available_seats:7, route_label:'خط اختبار قديم', fare_per_seat:10, booking_fee:0, current_lat:null, current_lng:null },
          { id:'future', opened_at:iso(now+60*60*1000), status:'open', boarding_closed_at:null, driver_name:'سائق رحلة مستقبلية', vehicle_type:'ميكروباص', plate_number:'م ع ر 789', service_area:'العبور الجديدة', total_seats:7, available_seats:7, route_label:'خط اختبار مستقبلي', fare_per_seat:10, booking_fee:0, current_lat:null, current_lng:null }
        ]
      };
      window.__busTripAudit = state;
      const makeQuery = table => {
        const filters = [];
        const q = {
          select(){ return q; },
          in(column, values){ filters.push({op:'in',column,values}); return q; },
          is(column, value){ filters.push({op:'is',column,value}); return q; },
          gte(column, value){ filters.push({op:'gte',column,value}); state.filters.push({op:'gte',column,value}); return q; },
          lte(column, value){ filters.push({op:'lte',column,value}); state.filters.push({op:'lte',column,value}); return q; },
          eq(column, value){ filters.push({op:'eq',column,value}); return q; },
          order(){ return q; },
          limit(){ return q; },
          async maybeSingle(){ return { data:null, error:null }; },
          then(resolve, reject){
            let data = [];
            if (table === 'bus_trips' && filters.some(x => x.op === 'gte' && x.column === 'opened_at')) {
              const lower = new Date(filters.find(x => x.op === 'gte' && x.column === 'opened_at').value).getTime();
              const upper = new Date(filters.find(x => x.op === 'lte' && x.column === 'opened_at').value).getTime();
              data = state.trips.filter(t => {
                const opened = new Date(t.opened_at).getTime();
                return ['open','full'].includes(t.status) && t.boarding_closed_at === null && opened >= lower && opened <= upper;
              });
            }
            return Promise.resolve({ data, error:null }).then(resolve, reject);
          }
        };
        return q;
      };
      const channel = { on(){ return channel; }, subscribe(){ return channel; } };
      window.supabase = { createClient: () => ({
        auth: {
          getSession: async () => ({ data:{session:{user:{id:'test-customer',email:'customer@example.test'}}}, error:null }),
          onAuthStateChange: () => ({ data:{subscription:{unsubscribe(){}}} })
        },
        from: table => makeQuery(table),
        rpc: async () => ({ data:null, error:null }),
        channel: () => channel,
        removeChannel: () => {}
      }) };
    })();
  `
}));

await page.route('https://unpkg.com/leaflet@1.9.4/dist/leaflet.css', route => route.fulfill({ status:200, contentType:'text/css', body:'' }));
await page.route('https://unpkg.com/leaflet@1.9.4/dist/leaflet.js', route => route.fulfill({
  status:200,
  contentType:'application/javascript',
  body:`
    const layer=()=>({ addTo(){return this}, on(){return this}, redraw(){return this}, remove(){return this} });
    window.L={
      map:()=>({setView(){return this},on(){return this},fitBounds(){return this},invalidateSize(){return this},eachLayer(){},removeLayer(){}}),
      tileLayer:()=>layer(),
      control:{zoom:()=>layer(),scale:()=>layer()},
      divIcon:()=>({}),
      marker:()=>layer(),
      polyline:()=>layer()
    };
  `
}));
await page.addInitScript(() => {
  Object.defineProperty(navigator, 'geolocation', { configurable:true, value:{
    getCurrentPosition(_success, failure){ failure({code:1,message:'denied'}); },
    watchPosition(){ return 1; },
    clearWatch(){}
  }});
});

await page.goto('http://127.0.0.1:4173/bus.html');
await page.waitForFunction(() => document.querySelector('#appPanel')?.classList.contains('hidden') === false);
await page.waitForFunction(() => document.querySelectorAll('#tripList .bus-card').length === 1);
assert.equal(await page.locator('#tripList .bus-card').count(), 1, 'only the current trip should be displayed');
assert.match(await page.locator('#tripList').innerText(), /سائق رحلة حديثة/);
assert.doesNotMatch(await page.locator('#tripList').innerText(), /سائق رحلة قديمة|سائق رحلة مستقبلية/);

const audit = await page.evaluate(() => window.__busTripAudit.filters);
const lower = audit.find(x => x.op === 'gte' && x.column === 'opened_at');
const upper = audit.find(x => x.op === 'lte' && x.column === 'opened_at');
assert.ok(lower, 'customer availability query must have a lower opened_at bound');
assert.ok(upper, 'customer availability query must have an upper opened_at bound');
assert.ok(Date.now() - new Date(lower.value).getTime() >= 24*60*60*1000 - 5000, 'lower bound must exclude trips older than 24 hours');
assert.ok(Date.now() - new Date(lower.value).getTime() <= 24*60*60*1000 + 5000, 'lower bound must be calculated from the current time');
assert.ok(Math.abs(Date.now() - new Date(upper.value).getTime()) < 5000, 'upper bound must exclude future-dated trips');
assert.deepEqual(errors, [], 'customer bus page must not emit uncaught browser errors');

await browser.close();
console.log('Bus customer stale-trip browser test passed.');
