import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const recovered = readFileSync(
  "supabase/recovered/20261219000300_atomic_food_order_creation.sql",
  "utf8",
);
const checkout = readFileSync("restaurant-checkout.html", "utf8");
const audit = readFileSync(
  "docs/food-order-atomic-historical-source-recovery-review-2026-12-24.md",
  "utf8",
);
const sourceSweep = readFileSync(
  "docs/food-order-schema-source-recovery-sweep-2026-12-24.md",
  "utf8",
);
const liveContract = readFileSync(
  "docs/food-order-live-schema-contract-readonly-2026-12-24.md",
  "utf8",
);

const checks = [
  ["historical source is preserved verbatim as a recovered reference",
    recovered.includes("create or replace function public.create_food_order_atomic") &&
    recovered.includes("create table if not exists public.food_order_submission_keys")],
  ["historical idempotency table has no normalized payload fingerprint",
    !/payload_hash|payload_fingerprint|request_fingerprint/i.test(recovered)],
  ["historical retry path returns an existing request without comparing payload",
    /if found then[\s\S]*?return v_existing_request_id;/i.test(recovered) &&
    !/payload_hash|payload_fingerprint|request_fingerprint/i.test(recovered)],
  ["historical function does not resolve active commercial tenant and branch",
    !/commercial\.business_tenants|commercial\.tenant_branches|commercial\.tenant_licenses|license_entitlements/i.test(recovered)],
  ["unsafe multi-write checkout is fail-closed by a disabled release flag",
    checkout.includes("const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false") &&
    checkout.includes("if(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED)") &&
    checkout.includes("لم يتم تنفيذ أي عملية حفظ") &&
    checkout.includes("db.from('service_requests').insert(") &&
    checkout.includes("db.from('restaurant_order_items').insert(lines)") &&
    checkout.includes("db.rpc('save_food_order_handoff'") &&
    !checkout.includes("create_food_order_atomic") &&
    checkout.indexOf("if(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED)") < checkout.indexOf("db.from('service_requests').insert(")],
  ["current release decision explicitly blocks transplant and production deployment",
    audit.includes("Do not restore or apply the historical migration unchanged") &&
    audit.includes("No production rows, schema, policies, functions, grants, triggers or migration ledger entries were changed")],
  ["schema source sweep records every checked branch and its non-truncated result",
    sourceSweep.includes("feature/maaref-commercial-platform") &&
    sourceSweep.includes("release/maaref-launch-2026-12-19") &&
    sourceSweep.includes("integration/maaref-release") &&
    sourceSweep.includes("qa/maaref-release-validation") &&
    sourceSweep.includes("truncated=false")],
  ["missing table migrations remain explicitly unrecovered",
    sourceSweep.includes("20261213143635") &&
    sourceSweep.includes("20261214084519") &&
    sourceSweep.includes("Do not reconstruct it from the current live catalog")],
  ["production ledger versions are recorded without treating ledger names as SQL source",
    sourceSweep.includes("list_migrations") &&
    sourceSweep.includes("restaurant_order_items_snapshots") &&
    sourceSweep.includes("restaurant_order_operations_and_dashboard") &&
    sourceSweep.includes("does **not** contain the SQL bodies")],
  ["free validation uses disposable CI PostgreSQL rather than a paid Supabase branch",
    audit.includes("No paid Supabase branch or paid database is required") &&
    audit.includes("ephemeral PostgreSQL service in GitHub Actions") &&
    audit.includes("subject to the account's included-minute limits")],
  ["atomic replay remains blocked until canonical order-table definitions are recovered",
    audit.includes("Do not replay the recovered atomic function against a hand-written approximation") &&
    audit.includes("canonical schema export from the owner")],
  ["commercial order eligibility is resolved server-side before order creation",
    audit.includes("active commercial tenant") &&
    audit.includes("active tenant-to-restaurant/branch link") &&
    audit.includes("published branch/menu") &&
    audit.includes("valid product/license entitlement") &&
    audit.includes("restaurants.max > 0") &&
    audit.includes("Never accept client-supplied tenant or entitlement IDs")],
  ["public storefront lookup is not treated as customer order authorization",
    audit.includes("only as public storefront data, not as proof")],
  ["live food-order trigger is verified as a no-op rather than inferred from its name",
    liveContract.includes("private.create_delivery_request_for_food_order()") &&
    liveContract.includes("only returns") &&
    liveContract.includes("no-op")],
  ["live delivery-partner enqueue is restricted to delivery child inserts",
    liveContract.includes("returns immediately for non-delivery requests") &&
    liveContract.includes("only when a `delivery` request is inserted")],
  ["live order-stage notification trigger is included in transactional test requirements",
    liveContract.includes("AFTER INSERT OR UPDATE OF status") &&
    liveContract.includes("rollback/notification tests")],
  ["historical candidate is checked against live function/table compatibility",
    liveContract.includes("8-argument `save_food_order_handoff` overload") &&
    liveContract.includes("item insert columns align") &&
    liveContract.includes("production catalog currently has **no**") &&
    liveContract.includes("public.food_order_submission_keys")],
  ["live lifecycle keeps delivery dispatch after restaurant readiness",
    liveContract.includes("do not create or dispatch delivery before restaurant readiness") &&
    liveContract.includes("unique partial index")],
  ["commercial tenant status and active organization-link states are evidence-backed",
    liveContract.includes("status='active'") &&
    liveContract.includes("tenant_organization_links") &&
    liveContract.includes("Allowed link states: `active`, `suspended`, `archived`")],
  ["commercial license dates, product lifecycle and restaurants.max are explicitly gated",
    liveContract.includes("trialing") &&
    liveContract.includes("grace_ends_at") &&
    liveContract.includes("restaurants.max") &&
    liveContract.includes("greater than zero")],
  ["public storefront visibility is not accepted as customer checkout authorization",
    liveContract.includes("not proof that an authenticated customer is authorized") &&
    liveContract.includes("tenant.manage_restaurants")],
  ["idempotency requires same-key payload hash comparison",
    liveContract.includes("same-key/different-hash retry must raise a conflict") &&
    liveContract.includes("normalized customer org")],
];

for (const [label, passed] of checks) {
  console.log((passed ? "PASS" : "FAIL") + ": " + label);
}
assert.ok(checks.every(([, passed]) => passed), "Recovered atomic checkout safety gate changed; review before proceeding.");
console.log("PASS historical atomic checkout safety gate (static provenance guard only; not runtime proof).");
