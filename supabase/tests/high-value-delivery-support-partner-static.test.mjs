import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("../proposals/high-value-delivery-support-partner-proposal-2026-12-27.sql", import.meta.url), "utf8");
const lower = sql.toLowerCase();

for (const token of [
  "restaurant_high_value_delivery_policies",
  "high_value_delivery_partner_support_requests",
  "high_value_delivery_partner_assignments",
  "high_value_delivery_partner_events",
  "request_high_value_delivery_partner_support",
  "support_assign_high_value_delivery_partner",
  "respond_high_value_delivery_partner_offer",
  "get_my_accepted_high_value_delivery_partner_task",
  "complete_high_value_delivery_partner_assistance",
  "restaurant_order_items",
  "restaurant_order_delivery_fee_snapshots",
  "delivery_fee_piasters",
  "support.manage",
  "support.read",
  "delivery_courier_profiles",
  "platform_delivery_assignments",
  "private.queue_maaref_notification",
  "for update",
  "for share",
]) assert.ok(lower.includes(token.toLowerCase()), `Missing high-value partner contract: ${token}`);

assert.match(sql, /sum\(i\.line_total_egp\)\*100/);
assert.match(sql, /v_food_total_piasters\+v_delivery_fee_piasters/);
assert.match(sql, /a\.status in \('accepted','heading_to_pickup','picked_up','heading_to_customer'\)/);
assert.match(sql, /m\.member_role='staff'/);
assert.match(sql, /cp\.company_status='active'/);
assert.match(sql, /a\.status='accepted'/);
assert.match(sql, /partner_courier_user_id=\(select auth\.uid\(\)\)/);
assert.match(sql, /where status in \('offered','accepted'\)/);
assert.match(sql, /status='completed'/);
assert.match(sql, /revoke all on public\.high_value_delivery_partner_assignments from public,anon,authenticated/);
assert.doesNotMatch(sql, /grant (select|insert|update|delete|all) on public\.high_value_delivery_partner_assignments to authenticated/i);
assert.doesNotMatch(sql, /update public\.restaurant_external_delivery_dispatch/i);
assert.doesNotMatch(sql, /update public\.service_requests\s+set status/i);

const courier = readFileSync(new URL("../../courier.html", import.meta.url), "utf8");
const support = readFileSync(new URL("../../support.html", import.meta.url), "utf8");
assert.match(courier, /request_high_value_delivery_partner_support/);
assert.match(courier, /respond_high_value_delivery_partner_offer/);
assert.match(courier, /complete_high_value_delivery_partner_assistance/);
assert.match(courier, /get_my_accepted_high_value_delivery_partner_task/);
assert.match(support, /support_assign_high_value_delivery_partner/);
assert.match(support, /support_list_high_value_delivery_partner_candidates/);
assert.match(support, /highValuePartnerPanel/);
console.log("High-value delivery support-partner static contract passed.");
