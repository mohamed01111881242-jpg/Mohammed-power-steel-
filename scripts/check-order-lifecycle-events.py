#!/usr/bin/env python3
"""Static safety contract for the additive cross-sector request lifecycle event foundation."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
migration = root / "supabase/migrations/20261209110000_service_request_lifecycle_events.sql"
workflow = (root / ".github/workflows/validate-platform-js.yml").read_text(encoding="utf-8")
customer = (root / "customer.html").read_text(encoding="utf-8")
customer_workspace = (root / "customer-workspace.js").read_text(encoding="utf-8")
timeline = (root / "maaref-order-timeline.js").read_text(encoding="utf-8")
provider = (root / "provider.html").read_text(encoding="utf-8")

if not migration.exists():
    raise SystemExit("Lifecycle event migration draft is missing")
sql = migration.read_text(encoding="utf-8")

checks = {
    "Lifecycle events are append-only through the client API": "grant select on public.service_request_events to authenticated" in sql and "grant insert" not in sql and "grant update" not in sql and "grant delete" not in sql,
    "Lifecycle events have RLS enabled": "alter table public.service_request_events enable row level security" in sql,
    "Read access is limited to participating customer/provider organizations": "private.is_org_member(r.organization_id)" in sql and "private.is_org_member(o.provider_organization_id)" in sql,
    "New requests create an initial lifecycle event": "'request_created'" in sql and "after insert on public.service_requests" in sql,
    "Status transitions are captured once per real change": "'request_status_changed'" in sql and "old.status is distinct from new.status" in sql,
    "Lifecycle events are published for realtime subscribers": "alter publication supabase_realtime add table public.service_request_events" in sql,
    "Customer timeline refreshes from realtime events": "customer-request-lifecycle" in customer_workspace and "postgres_changes" in customer_workspace,
    "Event writer is isolated with an empty search_path": "security definer" in sql and "set search_path = ''" in sql,
    "Timeline has a request/time index": "service_request_events_request_timeline_idx" in sql and "created_at desc" in sql,
    "Feature migration is validated by CI": "check-order-lifecycle-events.py" in workflow,
    "Migration is not auto-applied by this change": "NOT applied to production" in sql,
    "Existing customer and provider workspaces remain present": "customerWorkspace" in customer_workspace and "match_service_requests_for_provider" in provider,
    "Customer app loads the reusable lifecycle timeline": "maaref-order-timeline.js" in customer,
    "Customer workspace reads request events without breaking legacy deployments": "service_request_events" in customer_workspace and "if (!lifecycleResult.error)" in customer_workspace,
    "Timeline renderer escapes event text before rendering": "escapeHtml(event.event_type" in timeline and "Object.freeze({ render: render })" in timeline,
    "Provider workspace loads the shared timeline renderer": "maaref-order-timeline.js" in provider,
    "Provider workspace queries lifecycle events for matched requests": "loadProviderLifecycleEvents" in provider and "service_request_events" in provider,
    "Provider timeline gracefully ignores unavailable lifecycle schema": "if(error)return {}" in provider,
    "Accepted provider offers load their own lifecycle events": "activeOffers=offers.filter" in provider and "activeLifecycle" in provider,
    "Provider timeline refreshes from lifecycle realtime events": "table:'service_request_events'" in provider,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(f'{"OK" if passed else "FAIL"}: {name}')
if failed:
    raise SystemExit(f"{len(failed)} order lifecycle contract(s) failed")
print(f"Order lifecycle event contracts OK: {len(checks)} checks.")
