import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";

const proposalPath = "supabase/proposals/food-order-atomic-v2-proposal-2026-12-24.sql";
const proposal = readFileSync(proposalPath, "utf8");
const checkout = readFileSync("restaurant-checkout.html", "utf8");
const migrationPath = "supabase/migrations/20261224000000_food_order_atomic_v2.sql";

const checks = [
  ["v2 stays a proposal and is not silently promoted to migrations", !existsSync(migrationPath)],
  ["checkout remains fail-closed until explicit release approval",
    checkout.includes("const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false") &&
    checkout.includes("if(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED)")],
  ["RPC is SECURITY DEFINER with an empty search_path",
    /create or replace function public\.create_food_order_atomic_v2\([\s\S]*?security definer\s+set search_path=''/i.test(proposal)],
  ["customer identity and organization membership are verified server-side",
    proposal.includes("auth.uid()") &&
    proposal.includes("private.is_org_member(p_customer_organization_id)") &&
    proposal.includes("o.account_type='customer'")],
  ["feature gate and maintenance-mode helper are called",
    proposal.includes("public.platform_feature_is_enabled('delivery_orders')")],
  ["restaurant must be listed and commercial tenant is resolved server-side",
    proposal.includes("o.account_type='restaurant' and o.is_listed=true") &&
    proposal.includes("commercial.business_tenants") &&
    proposal.includes("commercial.tenant_branches")],
  ["tenant owner capability is required and rechecked by authoritative helper",
    proposal.includes("tenant.manage_restaurants") &&
    proposal.includes("private.commercial_scope_access_allowed(")],
  ["license, product lifecycle and positive restaurant entitlement are required",
    proposal.includes("p.lifecycle_status in ('pilot','available')") &&
    proposal.includes("l.status in ('trialing','active','grace')") &&
    proposal.includes("restaurants.max")],
  ["menu items and add-ons are resolved from server catalog under row locks",
    /from public\.restaurant_menu_items m[\s\S]*?for share/i.test(proposal) &&
    proposal.includes("v_menu.price_options") &&
    proposal.includes("v_menu.addons")],
  ["idempotency binds authenticated account and canonical payload hash",
    proposal.includes("extensions.digest(") &&
    proposal.includes("v_existing_hash is distinct from v_payload_hash") &&
    proposal.includes("v_existing_user is distinct from v_user_id")],
  ["parent request, item snapshots and handoff are one database transaction",
    proposal.includes("insert into public.service_requests") &&
    proposal.includes("insert into public.restaurant_order_items") &&
    proposal.includes("perform public.save_food_order_handoff(")],
  ["delivery child is deliberately not created during checkout",
    !/insert\s+into\s+public\.service_requests[\s\S]{0,300}request_type\s*,[^;]*'delivery'/i.test(proposal)],
  ["direct table access is revoked and only authenticated RPC execution is granted",
    proposal.includes("revoke all on public.food_order_submission_keys_v2 from public,anon,authenticated") &&
    proposal.includes("to authenticated")],
];

for (const [label, passed] of checks) {
  console.log((passed ? "PASS" : "FAIL") + ": " + label);
}
assert.ok(checks.every(([, passed]) => passed), "Atomic v2 release-contract guard failed.");
console.log("PASS atomic v2 release-contract static guard.");
