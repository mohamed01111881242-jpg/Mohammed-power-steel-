#!/usr/bin/env python3
"""Static contract: customer/provider direct tables and RPC calls must have migration sources."""
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
customer = (root / "customer.html").read_text(encoding="utf-8")
provider = (root / "provider.html").read_text(encoding="utf-8")
migration_dir = root / "supabase/migrations"
sql = "\n".join(p.read_text(encoding="utf-8", errors="replace") for p in migration_dir.glob("*.sql"))

pages = {"customer.html": customer, "provider.html": provider}
rpc_names = set()
table_names = set()
for source in pages.values():
    rpc_names.update(re.findall(r"\.rpc\(\s*['\"]([a-zA-Z0-9_]+)['\"]", source))
    table_names.update(re.findall(r"\.from\(\s*['\"]([a-zA-Z0-9_-]+)['\"]", source))

# Supabase Storage bucket, not a public-schema table.
storage_bucket = "marketplace-product-images"
table_names.discard(storage_bucket)

missing_rpc = sorted(name for name in rpc_names if not re.search(
    rf"\bfunction\s+(?:public\s*\.\s*)?{re.escape(name)}\s*\(", sql, re.I
))
missing_tables = sorted(name for name in table_names if not re.search(
    rf"\b(?:create\s+table\s+(?:if\s+not\s+exists\s+)?|alter\s+table\s+(?:if\s+exists\s+)?)(?:public\s*\.\s*)?{re.escape(name)}\b",
    sql, re.I
))
bucket_declared = bool(re.search(
    rf"\b{re.escape(storage_bucket)}\b", sql, re.I
))

print(f"Customer/provider RPCs found: {len(rpc_names)}")
print(f"Customer/provider direct tables found: {len(table_names)}")
print(f"Storage bucket reference present in migrations: {'OK' if bucket_declared else 'FAIL'}")
for name in missing_rpc:
    print(f"FAIL: RPC has no matching SQL function declaration: {name}")
for name in missing_tables:
    print(f"FAIL: direct table has no create/alter migration source: {name}")
if missing_rpc or missing_tables or not bucket_declared:
    raise SystemExit("Customer/provider migration-source contract failed.")
print("Customer/provider migration-source contracts OK.")
