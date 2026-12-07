#!/usr/bin/env python3
"""Verify AI workforce owner gate and allowed browser origins stay aligned using Python-native assertions."""
from pathlib import Path

edge = Path("supabase/functions/maaref-ai-workforce/index.ts").read_text(encoding="utf-8")
migration = Path("supabase/migrations/20261207120000_expose_platform_owner_check_for_ai_workforce.sql").read_text(encoding="utf-8")
pickup_migration = Path("supabase/migrations/20261207110000_restaurant_pickup_location_for_food_orders.sql").read_text(encoding="utf-8")

checks = {
    "legacy GitHub Pages origin remains allowed": '"https://mohamed01111881242-jpg.github.io"' in edge,
    "planned free Maaref Pages origin is allowed": '"https://maaref.pages.dev"' in edge,
    "origin is checked against an explicit allowlist": "allowedOrigins.has(origin)" in edge,
    "JSON responses use request-specific CORS headers": "const respond = (body: unknown, status = 200) => json(body, status, headers);" in edge,
    "owner-check RPC delegates to the existing private owner guard": "select private.is_platform_admin();" in migration,
    "owner-check RPC is SECURITY DEFINER with empty search_path": "security definer\nset search_path = ''" in migration,
    "owner-check RPC is not executable by anon": "from public, anon" in migration,
    "owner-check RPC is executable by authenticated": "to authenticated" in migration,
    "Edge Function invokes owner-check RPC": 'supabase.rpc("is_platform_owner")' in edge,
    "owner gate runs before action dispatch": edge.index('supabase.rpc("is_platform_owner")') < edge.index("if (action === \"agents\")"),
}
handoff = pickup_migration.split("create or replace function public.save_delivery_handoff", 1)[1].split("$$;", 1)[0]
checks["delivery handoff is restricted to the request creator"] = (
    "r.created_by into v_org_id,v_request_type,v_request_created_by" in handoff
    and "v_request_created_by is distinct from v_user" in handoff
    and "if not private.is_org_member(v_org_id)" not in handoff
)

failed = [name for name, ok in checks.items() if not ok]
for name, ok in checks.items():
    print(("OK" if ok else "FAIL") + ": " + name)
if failed:
    raise SystemExit("AI workforce owner/CORS regression: " + "; ".join(failed))
print("AI workforce owner/CORS contract OK.")
