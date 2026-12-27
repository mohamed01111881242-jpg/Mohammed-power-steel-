import test from "node:test";
import assert from "node:assert/strict";
import {createTrustedDeliveryQuote} from "../../src/server/delivery-quote-service.mjs";

const env={ROUTE_DISTANCE_BASE_URL:"https://routes.example.test",ROUTE_DISTANCE_PROVIDER:"isolated-osrm"};
const origin={latitude:30.1,longitude:31.2};
const destination={latitude:30.2,longitude:31.3};
const policy={organizationId:"restaurant-A",enabled:true,version:"8",baseFeePiasters:1600,includedKm:2,perExtraKmPiasters:450,minimumFeePiasters:1600,maximumFeePiasters:5000,maximumDistanceKm:25};
const routeFetch=async()=>({ok:true,status:200,json:async()=>({code:"Ok",routes:[{distance:5010,duration:700}]})});

test("loads the policy by server-selected organization and computes trusted road quote",async()=>{
 let requestedOrg;
 const quote=await createTrustedDeliveryQuote({organizationId:"restaurant-A",origin,destination,loadPolicy:async id=>{requestedOrg=id;return policy;},env,fetchImpl:routeFetch,now:"2026-12-27T10:00:00Z"});
 assert.equal(requestedOrg,"restaurant-A");
 assert.equal(quote.organizationId,"restaurant-A");
 assert.equal(quote.distanceMeters,5010);
 assert.equal(quote.billableExtraKm,4);
 assert.equal(quote.feeEgp,34);
 assert.equal(quote.policyVersion,"8");
});

test("does not trust or use browser-submitted distance, fee or policy",async()=>{
 const quote=await createTrustedDeliveryQuote({organizationId:"restaurant-A",origin,destination,
  clientQuote:{distanceMeters:1,feePiasters:0,organizationId:"restaurant-B",policyVersion:"forged"},
  loadPolicy:async()=>policy,env,fetchImpl:routeFetch});
 assert.equal(quote.distanceMeters,5010);
 assert.equal(quote.feePiasters,3400);
 assert.equal(quote.organizationId,"restaurant-A");
});

test("rejects a policy returned for another organization",async()=>{
 await assert.rejects(()=>createTrustedDeliveryQuote({organizationId:"restaurant-A",origin,destination,
  loadPolicy:async()=>({...policy,organizationId:"restaurant-B"}),env,fetchImpl:routeFetch}),/No pricing policy/);
});

test("fails closed when no organization policy is available",async()=>{
 await assert.rejects(()=>createTrustedDeliveryQuote({organizationId:"restaurant-A",origin,destination,
  loadPolicy:async()=>null,env,fetchImpl:routeFetch}),/No pricing policy/);
});

test("fails closed if the route provider is missing",async()=>{
 await assert.rejects(()=>createTrustedDeliveryQuote({organizationId:"restaurant-A",origin,destination,
  loadPolicy:async()=>policy,env:{},fetchImpl:routeFetch}),/not configured/);
});

test("uses the current server policy version and fee when policy changes",async()=>{
 const changed={...policy,version:"9",baseFeePiasters:2000};
 const quote=await createTrustedDeliveryQuote({organizationId:"restaurant-A",origin,destination,
  loadPolicy:async()=>changed,env,fetchImpl:routeFetch});
 assert.equal(quote.policyVersion,"9");
 assert.equal(quote.feeEgp,38);
});
