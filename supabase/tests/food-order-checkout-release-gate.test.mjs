import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const checkout = readFileSync("restaurant-checkout.html", "utf8");
const restaurant = readFileSync("restaurant.html", "utf8");
const audit = readFileSync("supabase/audits/food-order-checkout-security-review-20261223.md", "utf8");

const parentWrite = checkout.indexOf("db.from('service_requests').insert(");
const itemWrite = checkout.indexOf("db.from('restaurant_order_items').insert(lines)");
const handoffWrite = checkout.indexOf("db.rpc('save_food_order_handoff'");

const checks = [
  ["checkout still exposes the three-write partial-commit path",
    parentWrite >= 0 && itemWrite > parentWrite && handoffWrite > itemWrite],
  ["checkout has not been switched to an uninstalled atomic RPC",
    !checkout.includes("create_food_order_atomic")],
  ["browser retry marker is not misrepresented as server idempotency",
    checkout.includes("sessionStorage.setItem(pendingOrderStorageKey") &&
    audit.includes("not a server-side idempotency guarantee")],
  ["the client attempt marker is persisted before the first database write",
    checkout.indexOf("sessionStorage.setItem(pendingOrderStorageKey,JSON.stringify(attemptRecord))") < parentWrite],
  ["parent creation can succeed before item snapshot insertion is attempted",
    parentWrite >= 0 && itemWrite > parentWrite &&
    checkout.includes("تم إنشاء الطلب رقم '+created.id+' لكن تعذر حفظ الأصناف")],
  ["item snapshots can persist before handoff RPC failure",
    itemWrite >= 0 && handoffWrite > itemWrite &&
    checkout.includes("تم إنشاء الطلب رقم '+created.id+' وحفظ الأصناف، لكن تعذر حفظ بيانات التوصيل")],
  ["partial failures preserve the request ID and block blind resubmission",
    checkout.includes("orderCreatedId=created.id") &&
    checkout.includes("else if(orderCreatedId&&!orderFinalized)") &&
    checkout.includes("لا تعِد إرسال الطلب")],
  ["published-menu preflight is present but runs in the browser",
    checkout.includes("async function verifyCartAgainstPublishedMenu()") &&
    checkout.includes("await verifyCartAgainstPublishedMenu();") &&
    audit.includes("runs in the customer's browser and can be bypassed by a modified client")],
  ["security review records missing server-side catalog price enforcement",
    audit.includes("does not compare the supplied item name, variant, unit price") &&
    audit.includes("submitted price is authoritative")],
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
console.log("PASS food-order checkout security release-gate guard (static contract only; no database/runtime proof).");
