#!/usr/bin/env python3
"""Static safety contract for direct organization job-application RPCs."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
sql = (root / "supabase/migrations/20261210100000_align_job_application_organization_types.sql").read_text(encoding="utf-8")
provider = (root / "provider.html").read_text(encoding="utf-8")
customer = (root / "customer.html").read_text(encoding="utf-8")

functions = {
    m.group(1): m.group(0)
    for m in re.finditer(
        r"create\\s+or\\s+replace\\s+function\\s+public\\.([a-z0-9_]+)\\s*\\([\\s\\S]*?(?=\\ncreate\\s+or\\s+replace\\s+function|\\Z)",
        sql, re.I
    )
}
expected = {"list_open_job_organizations", "submit_organization_job_application"}
assert expected <= functions.keys(), f"Missing job application RPCs: {sorted(expected-functions.keys())}"

for name in expected:
    block = functions[name]
    assert re.search(r"\\bsecurity\\s+definer\\b", block, re.I), f"{name} must declare SECURITY DEFINER"
    assert re.search(r"\\bset\\s+search_path\\s*=\\s*''", block, re.I), f"{name} must pin an empty search_path"
    assert "auth.uid()" in block, f"{name} must bind access to the authenticated user"
    assert re.search(rf"revoke\\s+all\\s+on\\s+function\\s+public\\.{name}\\s*\\(", sql, re.I), f"{name} must revoke default PUBLIC execution"
    assert re.search(rf"grant\\s+execute\\s+on\\s+function\\s+public\\.{name}\\s*\\([^;]*?\\)\\s+to\\s+authenticated", sql, re.I), f"{name} must grant execution only to authenticated"

allowed = {"company", "contractor", "workshop", "factory", "professional", "supplier", "restaurant"}
for account_type in allowed:
    assert f"'{account_type}'" in sql, f"Expected supported organization type {account_type} is missing"
assert "'customer'" not in re.search(r"account_type\\s+in\\s*\\(([^)]*)\\)", sql, re.I).group(1), "Customer accounts must not appear in job directory"
assert "is_listed = true" in sql, "Only listed organizations may appear or accept applications"
assert "Already a member" in sql, "Existing members must not submit duplicate join applications"
assert "status in ('pending', 'waitlisted')" in sql, "Pending application deduplication is missing"
assert "on conflict" not in sql.lower(), "Do not silently overwrite an existing application via a broad conflict target"
assert "Authentication required" in sql, "Unauthenticated application submission must fail closed"

# The UI should use the RPC contract and never directly write the protected table.
assert "list_open_job_organizations" in provider, "Provider-facing organization directory RPC is not wired"
assert "submit_organization_job_application" in provider, "Provider application submission RPC is not wired"
assert not re.search(r"""from\\(\s*['"]organization_job_applications['"]\s*\\)\\s*\\.insert""", provider), "Provider UI must not bypass the protected application RPC"

print("Organization job-application static contracts: OK")
print("This verifies source contracts only; it does not execute PostgreSQL or deploy the migration.")
