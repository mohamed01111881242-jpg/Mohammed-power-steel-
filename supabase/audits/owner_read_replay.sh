#!/usr/bin/env bash
set -euo pipefail

: "${DB_URL:?DB_URL must point to the disposable local Supabase database}"

apply_sql() {
  local file="$1"
  echo "::group::Apply isolated owner dependency: $file"
  psql "$DB_URL" -X -v ON_ERROR_STOP=1 -f "$file"
  echo "::endgroup::"
}

# The local Supabase stack supplies auth.users, auth.uid(), PostgREST and roles.
# Keep the documented legacy bootstrap order; do not enable global migrations.
apply_sql supabase/schema.sql
apply_sql supabase/subscriptions.sql
apply_sql supabase/migrations/20261127173046_subscription_policy_and_private_rls_helpers.sql
apply_sql supabase/migrations/20261127_directory_and_profiles.sql

# Minimal owner-read dependency closure only. This deliberately excludes the
# unrelated courier/platform migration history and does not edit canonical SQL.
apply_sql supabase/migrations/20261217180000_commercial_catalog_licensing_foundation.sql
apply_sql supabase/migrations/20261217190000_commercial_initial_catalog_entries.sql
apply_sql supabase/migrations/20261217200000_commercial_tenant_memberships.sql
apply_sql supabase/migrations/20261217210000_commercial_owner_control_rpcs.sql
apply_sql supabase/migrations/20261217220000_commercial_reseller_operations.sql

# These two grant migrations add columns selected by the portal read RPCs.
# They must precede 17240000 even though their timestamp sorts after it.
apply_sql supabase/migrations/20261217250000_commercial_owner_catalog_controls.sql
apply_sql supabase/migrations/20261217250100_commercial_reseller_grant_revocation.sql
apply_sql supabase/migrations/20261217240000_commercial_portal_rpcs.sql

apply_sql supabase/migrations/20261217260000_commercial_financial_ledger_and_settlements.sql
# The financial dashboard selects billing_period_start/end, so its schema extension must precede function creation.
apply_sql supabase/migrations/20261217350000_commercial_invoice_billing_periods.sql
apply_sql supabase/migrations/20261217270000_commercial_finance_history_and_dashboards.sql
apply_sql supabase/migrations/20261217280000_commercial_owner_admin_directory.sql
# Company onboarding/status RPCs are required by the isolated owner browser write checks.
apply_sql supabase/migrations/20261217290000_commercial_owner_company_management.sql
# The owner catalog migration replaces the portal RPC and deliberately returns inactive plans too,
# so the company wizard can display them with explicit ineligibility reasons.
apply_sql supabase/migrations/20261217300000_commercial_owner_catalog_management.sql
apply_sql supabase/migrations/20261223100000_commercial_owner_direct_tenant_contact_email.sql
apply_sql supabase/migrations/20261217330000_commercial_owner_access_policies.sql
apply_sql supabase/migrations/20261222100000_commercial_owner_restaurant_delivery_capabilities.sql
# Restaurant company portal and branch permission dependency slice.
apply_sql supabase/migrations/20261217360000_commercial_tenant_branding_and_dashboard.sql
apply_sql supabase/migrations/20261217370000_commercial_tenant_operating_units.sql
apply_sql supabase/migrations/20261217380000_commercial_plan_entitlement_controls.sql
apply_sql supabase/migrations/20261217400000_commercial_tenant_restaurant_branches.sql
apply_sql supabase/migrations/20261218100000_commercial_company_support_desk.sql
apply_sql supabase/migrations/20261221140000_commercial_owner_audit_corrections.sql

echo "Isolated owner-read dependency replay completed."
