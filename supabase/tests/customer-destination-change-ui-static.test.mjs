import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const html = readFileSync(new URL("../../customer.html", import.meta.url), "utf8");
assert.match(html, /CUSTOMER_DESTINATION_CHANGE_RELEASE_ENABLED=false/);
assert.match(html, /data-destination-change-open/);
assert.match(html, /MaarefRouting\.mountMap/);
assert.match(html, /functions\.invoke\('restaurant-delivery-quote'/);
assert.match(html, /preview_my_food_order_destination_change/);
assert.match(html, /accept_my_food_order_destination_change/);
assert.match(html, /requires_customer_acceptance!==true/);
assert.match(html, /incremental_fee_piasters/);
assert.match(html, /data-destination-change-accept/);
assert.match(html, /data-destination-change-decline/);
assert.match(html, /CUSTOMER_DESTINATION_CHANGE_RELEASE_ENABLED\)return/);
assert.match(html, /p_idempotency_key:draft\.idempotencyKey/);
assert.match(html, /لم يتغير عنوانك بعد/);
assert.match(html, /العنوان الأصلي ما زال كما هو/);

const inlineScripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(match => match[1]);
assert.ok(inlineScripts.length > 0, "customer page must include its application script");
for (const script of inlineScripts) new vm.Script(script);
console.log("Customer destination-change consent UI contract passed; release remains disabled pending COD integration.");
