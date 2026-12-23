import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const foundation = await readFile("supabase/migrations/20261217180000_commercial_catalog_licensing_foundation.sql", "utf8");
const access = await readFile("supabase/migrations/20261217330000_commercial_owner_access_policies.sql", "utf8");
const finance = await readFile("supabase/migrations/20261217260000_commercial_financial_ledger_and_settlements.sql", "utf8");
const support = await readFile("supabase/migrations/20261218100000_commercial_company_support_desk.sql", "utf8");

function triggerCount(sql, table, functionName) {
  const pattern = new RegExp(
    String.raw`create trigger\s+[^;]+?\s+(?:after|before)\s+[^;]+?\s+on\s+commercial\.${table}\s+for each row execute function\s+commercial\.${functionName}\s*\(\s*\)\s*;`,
    "gi",
  );
  return [...sql.matchAll(pattern)].length;
}

// Characterization tests: these assertions deliberately capture the current
// known risks. They do NOT certify that the current audit coverage is adequate.
assert.equal(triggerCount(foundation, "tenant_licenses", "capture_audit_event"), 2,
  "Foundation source contains duplicate historical trigger declarations; correction migration must remove one at runtime.");
assert.equal(triggerCount(access, "owner_access_policies", "capture_audit_event"), 1,
  "Access-policy source declares one generic trigger; correction migration removes it to avoid duplicate events.");
assert.match(access, /insert into commercial\.audit_log[\s\S]*?'owner_access_policy_changed'/i,
  "Expected explicit owner access-policy audit event was not found.");

for (const table of ["invoices", "collection_reports", "settlement_records", "reseller_financial_terms"]) {
  assert.equal(triggerCount(finance, table, "capture_audit_event"), 0,
    `Finance coverage is supplied by the later correction migration or immutable history; review before changing this characterization test.`);
}
assert.match(finance, /create trigger commercial_financial_ledger_immutable before update or delete on commercial\.financial_ledger/i,
  "Financial ledger append-only trigger is missing.");

assert.match(support, /create trigger commercial_support_audit_immutable before update or delete on commercial\.support_case_audit/i,
  "Support audit append-only trigger is missing.");
assert.match(support, /insert into commercial\.support_case_audit/i,
  "Support case audit writes were not found.");

console.log("PASS audit characterization: known duplicate/missing audit coverage and append-only protections are explicitly detected.");
console.log("NOTE: Passing this test documents known gaps; it is not approval to enable CRUD.");
