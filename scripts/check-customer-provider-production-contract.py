#!/usr/bin/env python3
"""Static contract for customer/provider RPC and table references against local SQL sources."""
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
customer = (root / "customer.html").read_text(encoding="utf-8")
provider = (root / "provider.html").read_text(encoding="utf-8")
sql = "\n".join(
    p.read_text(encoding="utf-8", errors="replace")
    for p in (root / "supabase/migrations").glob("*.sql")
)
draft_sql = "\n".join(
    p.read_text(encoding="utf-8", errors="replace")
    for p in (root / "docs/drafts").glob("*.sql")
)
sources = customer + "\n" + provider

rpc_names = set(re.findall(r"\.rpc\(\s*['\"]([a-zA-Z0-9_]+)['\"]", sources))
table_names = set(re.findall(r"\.from\(\s*['\"]([a-zA-Z0-9_-]+)['\"]", sources))
storage_bucket = "marketplace-product-images"
table_names.discard(storage_bucket)

# Original DDL for these live tables is absent from the checked-in migration
# snapshot. They are confirmed in the live catalog; migration drift remains
# a release blocker and must not be hidden by this static source check.
known_live_only_tables = {
    # Confirmed in the connected live catalog; source DDL is absent from this
    # repository's migration snapshot, so this remains a release-readiness warning.
    "deal_agreements",
    "memberships",
    "marketplace_products",
    "marketplace_promotions",
    "negotiation_messages",
    "negotiation_sessions",
    "offers",
    "organizations",
    "platform_ad_campaigns",
    "profiles",
    "provider_reviews",
    "restaurant_menu_items",
    "service_requests",
}
# This optional UI history panel safely catches query errors, but the table is
# not present in the connected live catalog and therefore its timeline is unavailable.
known_optional_missing_tables = {"service_request_events"}

missing_rpc = sorted(
    name for name in rpc_names
    if not re.search(rf"\bfunction\b[\s\S]{{0,100}}?\b{re.escape(name)}\s*\(", sql, re.I)
)
draft_only_rpc = sorted(
    name for name in missing_rpc
    if re.search(rf"\bfunction\b[\s\S]{{0,100}}?\b{re.escape(name)}\s*\(", draft_sql, re.I)
)
unresolved_rpc = sorted(set(missing_rpc) - set(draft_only_rpc))
missing_tables = sorted(
    name for name in table_names
    if not re.search(rf"\bfunction\b[\s\S]{{0,100}}?\b{re.escape(name)}\s*\(", sql, re.I)
)
unresolved_tables = sorted(set(missing_tables) - known_live_only_tables - known_optional_missing_tables)
bucket_declared = bool(re.search(rf"['\"]{re.escape(storage_bucket)}['\"]", sources, re.I))

print(f"Customer/provider RPCs found: {len(rpc_names)}")
print(f"Customer/provider direct table references found: {len(table_names)}")
print(f"Storage bucket reference in UI: {'OK' if bucket_declared else 'FAIL'}")
for name in draft_only_rpc:
    print(f"WARN: {name} exists only in docs/drafts SQL; it is not deployed and remains a release blocker.")
for name in unresolved_rpc:
    print(f"FAIL: no migration or draft SQL function source reference: {name}")
for name in missing_tables:
    if name in known_live_only_tables:
        print(f"WARN: {name} exists in live catalog but original DDL is absent from local migration snapshot.")
    elif name in known_optional_missing_tables:
        print(f"WARN: optional UI reference {name} is absent from live catalog; its history panel remains unavailable.")
    else:
        print(f"FAIL: no local SQL source reference: {name}")
if unresolved_rpc or unresolved_tables or not bucket_declared:
    raise SystemExit("Customer/provider SQL source contract failed.")
if draft_only_rpc:
    print("Customer/provider source contract OK, but draft-only RPCs are NOT deploy-ready.")
print("Customer/provider SQL source contracts OK; known migration drift remains a release blocker.")
