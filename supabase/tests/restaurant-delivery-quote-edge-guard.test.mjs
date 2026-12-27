import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../functions/restaurant-delivery-quote/index.ts", import.meta.url), "utf8");
assert.match(source, /ROUTE_DISTANCE_BASE_URL/);
assert.match(source, /ROUTE_DISTANCE_PROVIDER/);
assert.match(source, /restaurant_delivery_pickup_locations/);
assert.match(source, /organization_delivery_pricing_policies/);
assert.match(source, /restaurant_delivery_quotes/);
assert.match(source, /auth\.getUser\(\)/);
assert.match(source, /AbortSignal\.timeout/);
assert.match(source, /maximum_distance_km/);
assert.match(source, /policy_version/);
assert.doesNotMatch(source, /router\.project-osrm\.org/);
assert.doesNotMatch(source, /payload\?\.distance|payload\?\.fee|payload\?\.delivery_fee/);
console.log("Restaurant delivery quote edge guard passed.");
