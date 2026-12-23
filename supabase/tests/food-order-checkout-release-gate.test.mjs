import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const checkout = readFileSync("restaurant-checkout.html", "utf8");
const restaurant = readFileSync("restaurant.html", "utf8");
const audit = readFileSync("supabase/audits/food-order-checkout-security-review-20261223.md", "utf8");

const checks = [
  ["checkout still exposes the three-write partial-commit path",
    checkout.includes("db.from('service_requests').insert(") &&
    checkout.includes("db.from('restaurant_order_items').insert(lines)") &&
    checkout.includes("db.rpc('save_food_order_handoff'")],
  ["checkout has not been switched to an uninstalled atomic RPC",
    !checkout.includes("create_food_order_atomic")],
  ["browser retry marker is not misrepresented as server idempotency",
    checkout.includes("sessionStorage.setItem(pendingOrderStorageKey") &&
    audit.includes("not a server-side idempotency guarantee")],
  ["security review records missing server-side catalog price enforcement",
    audit.includes("does not compare the supplied item name, variant, unit price") &&
    audit.includes("does not establish that the submitted price is authoritative")],
  ["security review records missing commercial tenant/license authorization",
    audit.includes("active license, branch publication, or a menu entitlement")],
  ["restaurant-ready delivery lifecycle remains separate",
    restaurant.includes("createRestaurantCourierTask(id,null)") &&
    restaurant.includes("if(stage==='ready')") &&
    audit.includes("Delivery creation must remain a later action after the restaurant marks the order ready")],
  ["historical atomic RPC limitations and schema provenance gap are documented",
    audit.includes("normalized payload hash") &&
    audit.includes("original CREATE TABLE migration is still missing")],
];

for (const [label, passed] of checks) {
  console.log((passed ? "PASS" : "FAIL") + ": " + label);
}
assert.ok(checks.every(([, passed]) => passed), "Food-order release-gate contract changed; review the audit and update this guard intentionally.");
console.log("PASS food-order checkout security release-gate guard.");
