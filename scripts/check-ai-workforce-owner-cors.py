#!/usr/bin/env python3
"""Verify AI workforce owner gate and allowed browser origins stay aligned."""
from pathlib import Path

edge = Path("supabase/functions/maaref-ai-workforce/index.ts").read_text(encoding="utf-8")
migration = Path("supabase/migrations/20261207120000_expose_platform_owner_check_for_ai_workforce.sql").read_text(encoding="utf-8")

checks = {
    "legacy GitHub Pages origin remains allowed": '"https://mohamed01111881242-jpg.github.io"' in edge,
    "planned free Maaref Pages origin is allowed": '"https://maaref.pages.dev"' in edge,
    "origin is checked against an explicit allowlist": "allowedOrigins.has(origin)" in edge,
    "JSON responses use request-specific CORS headers": "const respond = (body: unknown, status = 200) => json(body, status, headers);" in edge,
    "owner-check RPC delegates to the existing private owner guard": "select private.is_platform_admin();" in migration,
    "owner-check RPC is SECURITY DEFINER with empty search_path": "security definer\nset search_path = ''" in migration,
    "owner-check RPC is not executable by anon": "from public, anon" in migration,
    "owner-check RPC is executable by authenticated": "to authenticated" in migration,
}
failed = [name for name, ok in checks.items() if not ok]
for name, ok in checks.items():
    print(("OK" if ok else "FAIL") + ": " + name)
if failed:
    raise SystemExit("AI workforce owner/CORS regression: " + "; ".join(failed))
print("AI workforce owner/CORS contract OK.")
