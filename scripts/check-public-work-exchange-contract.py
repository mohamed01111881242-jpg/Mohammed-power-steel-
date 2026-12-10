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
assert re.search(r"revoke\s+all\s+on\s+function\s+public\.list_my_maaref_conversations\(\)\s+from\s+public,\s*anon", sql, re.I), \
    "Privileged conversation-list RPC is not revoked from PUBLIC/anon"
assert re.search(r"grant\s+execute\s+on\s+function\s+public\.list_my_maaref_conversations\(\)\s+to\s+authenticated", sql, re.I), \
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


# Privileged RPCs must be hardened consistently. SECURITY DEFINER is used here
# because direct table access is revoked; require an empty search_path and
# explicit authenticated-only execution for every public RPC.
function_blocks = {
    match.group(1): match.group(0)
    for match in re.finditer(
        r"create\s+or\s+replace\s+function\s+public\.([a-z0-9_]+)\s*\([\s\S]*?(?=\ncreate\s+or\s+replace\s+function|\Z)",
        sql, re.I
    )
}
for name in required_functions:
    block = function_blocks.get(name, "")
    assert re.search(r"\bsecurity\s+definer\b", block, re.I), (
        f"{name} must declare SECURITY DEFINER explicitly"
    )
    assert re.search(r"\bset\s+search_path\s*=\s*''", block, re.I), (
        f"{name} must pin an empty search_path"
    )
    assert re.search(
        rf"revoke\s+all\s+on\s+function\s+public\.{name}\s*\(",
        sql, re.I
    ), f"{name} must revoke default PUBLIC execution"
    assert re.search(
        rf"grant\s+execute\s+on\s+function\s+public\.{name}\s*\([^;]*?\)\s+to\s+authenticated",
        sql, re.I
    ), f"{name} must be granted explicitly to authenticated"

create_request = function_blocks["create_maaref_worker_request"]
assert "auth.uid()" in create_request and "Authentication required" in create_request, (
    "Worker request creation must require a signed-in owner"
)
assert "Do not include phone numbers or email addresses" in create_request, (
    "Worker request creation must reject contact details server-side"
)

set_status = function_blocks["set_maaref_worker_request_status"]
assert re.search(
    r"where\s+id\s*=\s*p_request_id\s+and\s+worker_user_id\s*=\s*v_user",
    set_status, re.I
), "Only the request owner may change its status"

respond = function_blocks["respond_to_maaref_worker_request"]
assert (
    "private.has_org_role" in respond
    and "r.status='open'" in respond
    and "r.expires_at>now()" in respond
), "Organization responses must require an authorized, active matching request"

consent = function_blocks["set_maaref_worker_contact_consent"]
assert "r.worker_user_id=v_user" in consent, (
    "Only the worker who owns the request may grant or revoke contact consent"
)
assert re.search(
    r"if\s+not\s+coalesce\(p_approved,false\)\s+then[\s\S]*?delete\s+from\s+public\.maaref_conversation_participants[\s\S]*?participant_role='provider'",
    consent, re.I
), "Revoking worker consent must remove provider chat participation"
assert "worker_contact_approved=coalesce(p_approved,false)" in consent, (
    "Contact consent state must be updated from the worker's explicit decision"
)

conversation_list = function_blocks["list_my_maaref_conversations"]
assert re.search(
    r"where\s+exists\s*\(select 1 from public\.maaref_conversation_participants",
    conversation_list, re.I
), "Conversation listing must be limited to actual participants"
assert "p.user_id=(select auth.uid())" in conversation_list, (
    "Conversation listing must bind membership to the current user"
)

matching_rpc = function_blocks["list_matching_maaref_worker_requests"]
assert "r.note" not in matching_rpc and "worker_user_id" not in matching_rpc, (
    "Provider matching results must not return private notes or worker identifiers"
)

print("Public work exchange static contracts: OK")
print("SQL is still a DRAFT; this check does not deploy or validate PostgreSQL execution.")
