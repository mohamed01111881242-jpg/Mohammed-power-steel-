import test from "node:test";
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";

const source = await readFile("supabase/functions/delivery-route-quote/index.ts","utf8");

test("delivery route quote requires trusted server-side provider configuration",()=>{
  assert.match(source,/ROUTE_DISTANCE_BASE_URL/);
  assert.match(source,/ROUTE_DISTANCE_PROVIDER/);
  assert.match(source,/Driving route provider is not configured/);
  assert.doesNotMatch(source,/router\.project-osrm\.org/);
});

test("delivery route quote bounds the provider request and validates road response",()=>{
  assert.match(source,/AbortSignal\.timeout\(5000\)/);
  assert.match(source,/Number\.isFinite\(road\.distance\)/);
  assert.match(source,/Number\.isFinite\(road\.duration\)/);
  assert.match(source,/road\.distance\s*<=\s*0/);
});

test("route provider identity is sourced from server configuration, not browser input",()=>{
  assert.match(source,/route_provider:\s*isRequester\s*\?\s*provider\s*:\s*null/);
  assert.doesNotMatch(source,/payload\?\.(?:route_provider|provider_url|route_url)/);
});
