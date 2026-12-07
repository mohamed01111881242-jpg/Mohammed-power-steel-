#!/usr/bin/env python3
"""Keep the owner UI, supervisor UI, and SQL staff allowlist in sync."""
from pathlib import Path
import re
import sys

admin = Path("admin.html").read_text(encoding="utf-8")
supervisor = Path("supervisor.html").read_text(encoding="utf-8")
migration = Path(
    "supabase/migrations/20261207100000_expand_platform_staff_permissions.sql"
).read_text(encoding="utf-8")

key_pattern = re.compile(r"['\"]([a-z]+\.(?:read|manage|review|moderate))['\"]")
admin_keys = set(re.findall(
    r'<input[^>]*type=["\']checkbox["\'][^>]*value=["\']([^"\']+)["\']',
    admin,
    re.IGNORECASE,
))
supervisor_keys = set(key_pattern.findall(supervisor))
sql_keys = set(key_pattern.findall(migration))

# The SQL migration contains both the table constraint and RPC allowlist.
# Ensure each UI permission is accepted by the SQL-side list.
errors = []
if not admin_keys:
    errors.append("No permission checkboxes found in admin.html")
if not supervisor_keys:
    errors.append("No permission labels found in supervisor.html")
if admin_keys != supervisor_keys:
    errors.append(
        "Owner and supervisor UI permission sets differ: "
        f"owner-only={sorted(admin_keys - supervisor_keys)}, "
        f"supervisor-only={sorted(supervisor_keys - admin_keys)}"
    )
if admin_keys != sql_keys:
    errors.append(
        "UI and SQL migration permission sets differ: "
        f"UI-only={sorted(admin_keys - sql_keys)}, "
        f"SQL-only={sorted(sql_keys - admin_keys)}"
    )
if "private.is_platform_admin()" not in migration:
    errors.append("SQL staff assignment must remain restricted to the platform owner")
if "platform_admin_audit_log" not in migration:
    errors.append("SQL staff assignment must retain the admin audit log")
if "The platform owner cannot be managed as staff" not in migration:
    errors.append("SQL staff assignment must protect the immutable platform owner")

if errors:
    print("\n".join(f"FAIL: {error}" for error in errors))
    sys.exit(1)

print(
    "Platform staff permission contract OK: "
    f"{len(admin_keys)} permissions match across owner UI, supervisor UI, and SQL."
)
