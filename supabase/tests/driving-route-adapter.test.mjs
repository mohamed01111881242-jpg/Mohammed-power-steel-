import test from "node:test";
import assert from "node:assert/strict";
import {getDrivingRoadRoute} from "../../src/server/driving-route-adapter.mjs";
const env={ROUTE_DISTANCE_BASE_URL:"https://routes.example.test",ROUTE_DISTANCE_PROVIDER:"isolated-osrm"};
const coords={origin:{latitude:30.1,longitude:31.2},destination:{latitude:30.2,longitude:31.3}};
function fakeFetch(payload,status=200){return async(url,options)=>({ok:status>=200&&status<300,status,json:async()=>payload,url:String(url),options});}
test("requests a driving route using server-configured provider and coordinate order",async()=>{
 let seen;
 const route=await getDrivingRoadRoute({...coords,env,fetchImpl:async(url,options)=>{seen={url:new URL(url),options};return {ok:true,status:200,json:async()=>({code:"Ok",routes:[{distance:5234.6,duration:740}]})};}});
 assert.equal(seen.url.pathname,"/route/v1/driving/31.2,30.1;31.3,30.2");
 assert.equal(seen.url.searchParams.get("overview"),"false");
 assert.equal(route.distanceMeters,5234.6);assert.equal(route.distanceSource,"road_route");assert.equal(route.profile,"driving");
 assert.equal(route.provider,"isolated-osrm");assert.equal(route.durationSeconds,740);
});
test("fails closed when provider is not configured",async()=>assert.rejects(()=>getDrivingRoadRoute({...coords,env:{},fetchImpl:fakeFetch({})}),/not configured/));
test("rejects invalid coordinates before network access",async()=>{let called=false;await assert.rejects(()=>getDrivingRoadRoute({...coords,origin:{latitude:120,longitude:31},env,fetchImpl:async()=>{called=true;}}),/origin latitude/);assert.equal(called,false);});
test("rejects provider response without a road route",async()=>assert.rejects(()=>getDrivingRoadRoute({...coords,env,fetchImpl:fakeFetch({code:"NoRoute",routes:[]})}),/no valid road route/));
test("rejects HTTP failures",async()=>assert.rejects(()=>getDrivingRoadRoute({...coords,env,fetchImpl:fakeFetch({},503)}),/HTTP 503/));
test("rejects malformed distance and duration",async()=>assert.rejects(()=>getDrivingRoadRoute({...coords,env,fetchImpl:fakeFetch({code:"Ok",routes:[{distance:0,duration:-1}]})}),/no valid road route/));
