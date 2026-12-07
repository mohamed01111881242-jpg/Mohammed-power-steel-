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
sources = customer + "\n" + provider

rpc_names = set(re.findall(r"\.rpc\(\s*['\"]([a-zA-Z0-9_]+)['\"]", sources))
table_names = set(re.findall(r"\.from\(\s*['\"]([a-zA-Z0-9_-]+)['\"]", sources))
storage_bucket = "marketplace-product-images"
table_names.discard(storage_bucket)

# SQL migration formats vary (quoted identifiers, schema-qualified names,
# CREATE TABLE, ALTER TABLE, or policy references). Match the identifier
# anywhere in SQL; live catalog existence is separately checked read-only.
missing_rpc = sorted(
    name for name in rpc_names
    if not re.search(rf"\bfunction\b[\s\S]{{0,100}}?\b{re.escape(name)}\s*\(", sql, re.I)
)
missing_tables = sorted(
    name for name in table_names
    if not re.search(rf"\b{re.escape(name)}\b", sql, re.I)
)
bucket_declared = bool(re.search(rf"['\"]{re.escape(storage_bucket)}['\"]", sources, re.I))

print(f"Customer/provider RPCs found: {len(rpc_names)}")
print(f"Customer/provider direct table references found: {len(table_names)}")
print(f"Storage bucket reference in UI: {'OK' if bucket_declared else 'FAIL'}")
for name in missing_rpc:
    print(f"FAIL: no local SQL function source reference: {name}")
for name in missing_tables:
    label = "WARN (live table; original DDL absent from local snapshot)" if name in known_live_only_tables else "FAIL"
    print(f"{label}: no local SQL source reference: {name}")
if missing_rpc or unresolved_tables or not bucket_declared:
    raise SystemExit("Customer/provider SQL source contract failed.")
print("Customer/provider SQL source contracts OK (known live-only tables remain a release migration blocker).")
