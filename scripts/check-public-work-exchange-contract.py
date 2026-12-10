#!/usr/bin/env python3
"""Static safety/contract checks for the public Maaref work exchange draft and UI."""
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sql = (root / "docs/drafts/MAAREF_PUBLIC_WORK_EXCHANGE.sql").read_text(encoding="utf-8")
customer = (root / "customer.html").read_text(encoding="utf-8")
provider = (root / "provider.html").read_text(encoding="utf-8")
chat = (root / "maaref-chat.js").read_text(encoding="utf-8")

required_functions = {
    "upsert_organization_worker_preferences",
    "create_maaref_worker_request",
    "list_my_maaref_worker_requests",
    "get_organization_worker_preferences",
    "set_maaref_worker_request_status",
    "list_matching_maaref_worker_requests",
    "respond_to_maaref_worker_request",
    "list_my_maaref_worker_request_responses",
    "set_maaref_worker_contact_consent",
    "list_my_maaref_conversations",
}
functions = set(re.findall(
    r"create\s+or\s+replace\s+function\s+public\.([a-z0-9_]+)\s*\(",
    sql, re.I
))
assert required_functions <= functions, f"Missing SQL functions: {sorted(required_functions-functions)}"
assert len(re.findall(r"\bas\s+\$\$", sql, re.I)) == len(re.findall(r"\$\$;", sql)), \
    "Unbalanced SQL dollar-quoted function bodies"
assert not re.search(r"\bas\s+\$(?:\s|$)|(?:^|\n)\$;", sql), "Broken single-dollar SQL delimiter remains"

for table in (
    "organization_worker_preferences",
    "maaref_worker_requests",
    "maaref_worker_request_responses",
):
    assert re.search(rf"alter\s+table\s+public\.{table}\s+enable\s+row\s+level\s+security", sql, re.I), \
        f"RLS is not enabled on {table}"
    assert re.search(rf"revoke\s+all\s+on\s+public\.{table}\s+from\s+anon,\s*authenticated", sql, re.I), \
        f"Direct API access is not revoked on {table}"

assert "private.has_org_role" in sql, "Organization role check is missing"
assert "'worker_organization'" in sql, "Worker conversation type is missing"
assert "'worker','provider'" in re.sub(r"\s+", "", sql), "Worker/provider participant roles are missing"
assert "maaref_worker_exchange_conversation_unique" in sql, "Unique worker chat index is missing"
assert "worker_contact_approved" in sql and "worker_contact_declined" in sql, "Explicit worker consent/decline state is missing"
assert re.search(r"revoke\\s+all\\s+on\\s+function\\s+public\\.list_my_maaref_conversations\\(\\)\\s+from\\s+public,\\s*anon", sql, re.I), \
    "Privileged conversation-list RPC is not revoked from PUBLIC/anon"
assert re.search(r"grant\\s+execute\\s+on\\s+function\\s+public\\.list_my_maaref_conversations\\(\\)\\s+to\\s+authenticated", sql, re.I), \
    "Privileged conversation-list RPC is not explicitly granted to authenticated"
assert "'system'" in sql and "'work_exchange'" not in sql, "Unsupported notification category found"
assert not re.search(r"worker_user_id\s*,\s*(?:phone|email)|returns\s+table\([^)]*(?:phone|email)", sql, re.I), \
    "A provider-facing result appears to expose worker contact details"

# The provider UI renders r.note; the matching RPC must return it.
matching = re.search(
    r"create\s+or\s+replace\s+function\s+public\.list_matching_maaref_worker_requests\b[\s\S]*?(?=\ncreate\s+or\s+replace\s+function|\Z)",
    sql, re.I
)
assert matching and not re.search(r"\bnote\s+text\b", matching.group(0), re.I), \
    "Private worker notes must not be returned to providers"
assert "Do not include phone numbers or email addresses" in sql, \
    "Public work request contact-detail guard is missing"
assert "لا تكتب رقم هاتف أو بريدًا إلكترونيًا" in customer, \
    "Customer UI does not warn against publishing contact details"
assert "r.note||" not in provider, "Private worker notes are rendered in provider UI"

ui_rpcs = set(re.findall(
    r"\.rpc\(\s*['\"]([a-zA-Z0-9_]+)['\"]",
    customer + "\n" + provider
))
exchange_ui_rpcs = {
    "create_maaref_worker_request",
    "list_my_maaref_worker_requests",
    "set_maaref_worker_request_status",
    "list_my_maaref_worker_request_responses",
    "set_maaref_worker_contact_consent",
    "get_organization_worker_preferences",
    "upsert_organization_worker_preferences",
    "list_matching_maaref_worker_requests",
    "respond_to_maaref_worker_request",
}
assert exchange_ui_rpcs <= ui_rpcs, \
    f"UI RPC calls missing: {sorted(exchange_ui_rpcs-ui_rpcs)}"
assert "worker_organization:'العامل ↔ جهة العمل'" in chat, "Chat UI label is missing"
assert "رفض التواصل</button>" in customer and "سحب موافقة التواصل" in customer, \
    "Worker decline or consent revocation controls are missing"

print("Public work exchange static contracts: OK")
print("SQL is still a DRAFT; this check does not deploy or validate PostgreSQL execution.")
