#!/usr/bin/env node
/**
 * Read-only inventory gate for the 39 commercial migration candidates.
 * This checks names and deterministic ordering only; it does not establish
 * historical production provenance or prove that the SQL is safe to apply.
 */
import { readdirSync } from "node:fs";
import { join } from "node:path";

const directory = join(process.cwd(), "supabase/migrations");
const expected = [
  "20261217180000_commercial_catalog_licensing_foundation.sql",
  "20261217190000_commercial_initial_catalog_entries.sql",
  "20261217200000_commercial_tenant_memberships.sql",
  "20261217210000_commercial_owner_control_rpcs.sql",
  "20261217220000_commercial_reseller_operations.sql",
  "20261217230000_commercial_tenant_invitation_acceptance.sql",
  "20261217240000_commercial_portal_rpcs.sql",
  "20261217250000_commercial_owner_catalog_controls.sql",
  "20261217250100_commercial_reseller_grant_revocation.sql",
  "20261217260000_commercial_financial_ledger_and_settlements.sql",
  "20261217270000_commercial_finance_history_and_dashboards.sql",
  "20261217280000_commercial_owner_admin_directory.sql",
  "20261217290000_commercial_owner_company_management.sql",
  "20261217300000_commercial_owner_catalog_management.sql",
  "20261217310000_commercial_owner_license_management.sql",
  "20261217320000_commercial_reseller_permissions_and_audit.sql",
  "20261217330000_commercial_owner_access_policies.sql",
  "20261217340000_commercial_tenant_team_permissions.sql",
  "20261217350000_commercial_invoice_billing_periods.sql",
  "20261217360000_commercial_tenant_branding_and_dashboard.sql",
  "20261217370000_commercial_tenant_operating_units.sql",
  "20261217380000_commercial_plan_entitlement_controls.sql",
  "20261217380100_commercial_tenant_delivery_workspace.sql",
  "20261217400000_commercial_tenant_restaurant_branches.sql",
  "20261217400100_commercial_public_tenant_storefront.sql",
  "20261218100000_commercial_company_support_desk.sql",
  "20261218110000_commercial_support_notifications_and_company_cases.sql",
  "20261218120000_commercial_support_permission_hardening.sql",
  "20261218130000_fix_commercial_support_scoped_staff_lookup.sql",
  "20261218140000_commercial_support_company_target_directory.sql",
  "20261218150000_commercial_support_critical_owner_alerts.sql",
  "20261218160000_commercial_support_assist_and_unassigned_alerts.sql",
  "20261218170000_commercial_support_l2_scope_and_team_privacy.sql",
  "20261221140000_commercial_owner_audit_corrections.sql",
  "20261222100000_commercial_owner_restaurant_delivery_capabilities.sql",
  "20261223100000_commercial_owner_direct_tenant_contact_email.sql",
  "20261223120000_commercial_public_menu_unit_visibility_fix.sql",
  "20261223140000_harden_commercial_license_issuance.sql",
  "20261223150000_commercial_addon_request_lifecycle.sql"
];
const actual = readdirSync(directory)
  .filter((name) => /^\d+_(?:commercial_|fix_commercial_|harden_commercial_)/.test(name))
  .sort();
const missing = expected.filter((name) => !actual.includes(name));
const unexpected = actual.filter((name) => !expected.includes(name));
const unsorted = expected.some((name, index) => index > 0 && expected[index - 1] > name);

if (missing.length || unexpected.length || unsorted || expected.length !== 39) {
  console.error(JSON.stringify({ expectedCount: expected.length, actualCount: actual.length, missing, unexpected, unsorted }, null, 2));
  process.exit(1);
}
console.log(JSON.stringify({
  status: "inventory-ok",
  expectedCount: expected.length,
  actualCount: actual.length,
  first: expected[0],
  last: expected.at(-1),
  note: "Name/order inventory only; not production provenance and not SQL execution evidence."
}, null, 2));
