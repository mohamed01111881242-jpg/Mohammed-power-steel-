from pathlib import Path
import re
import sys

edge_path = Path("supabase/functions/maaref-ai-workforce/index.ts")
sql_path = Path("docs/database/MAAREF_AI_WORKFORCE_SCHEMA_DRAFT.sql")
ui_path = Path("ai-workforce.html")
edge = edge_path.read_text(encoding="utf-8")
sql = sql_path.read_text(encoding="utf-8")
ui = ui_path.read_text(encoding="utf-8")

checks = {
    "edge function authenticates the session": "supabase.auth.getUser()" in edge,
    "edge function enforces platform-owner access": 'supabase.rpc("is_platform_owner")' in edge,
    "task and meeting writes fail closed until transactional RPCs are reviewed": 'const transactionalWritesReady = false;' in edge and 'mutatingActions.has(action) && !transactionalWritesReady' in edge and 'code: "transactional_writes_not_ready"' in edge,
    "AI provider is disabled unless explicitly opted in server-side": 'Deno.env.get("MAAREF_AI_ENABLED") !== "true"' in edge and edge.index('Deno.env.get("MAAREF_AI_ENABLED") !== "true"') < edge.index('fetch("https://api.openai.com/v1/responses"'),
    "disabled AI path explains spend protection": 'code: "ai_disabled"' in edge and "حد إنفاق يومي" in edge,
    "task assignment verifies enabled employee": 'eq("is_enabled", true).maybeSingle()' in edge,
    "meeting creation verifies enabled participants": '.in("agent_key", agentKeys).eq("is_enabled", true)' in edge,
    "failed audit writes are surfaced": "audit_saved: false" in edge,
    "meeting rollback failure is surfaced": "rollbackError" in edge,
    "meeting can only start from scheduled state": 'if (action === "start_meeting")' in edge and '.eq("status", "scheduled")' in edge,
    "meeting can only complete after it starts": '.eq("status", "in_progress")' in edge and 'ended_at: new Date().toISOString()' in edge,
    "meeting lifecycle actions are allowlisted": '"start_meeting"' in edge and '"complete_meeting"' in edge,
    "task status updates are allowlisted": '"update_task_status"' in edge,
    "task status changes use an expected-state guard": '.eq("id", taskId).eq("status", expectedStatus)' in edge,
    "task completion requires explicit owner confirmation": 'nextStatus === "completed" && body.confirm_completion !== true' in edge,
    "completed tasks record the approving platform owner": 'taskUpdate.approved_by = user.id' in edge,
    "task status transitions are restricted": 'queued: ["in_progress", "blocked", "cancelled"]' in edge and 'needs_approval: ["completed", "in_progress", "blocked"]' in edge,
    "task updates are granted to authenticated owner-scoped RLS": "grant select, insert, update on public.maaref_ai_tasks to authenticated;" in sql,
    "SQL exposes platform-owner check": "create or replace function public.is_platform_owner()" in sql,
    "SQL RLS policy uses immutable platform-admin helper": "using ((select private.is_platform_admin())) with check ((select private.is_platform_admin()))" in sql,
    "SQL dollar-quoted blocks are balanced": len(re.findall(r"\$\$", sql)) % 2 == 0 and len(re.findall(r"\$\$", sql)) >= 4,
    "preview uses platform-owner check": "db.rpc('is_platform_owner')" in ui,
    "preview does not use organization-owner membership shortcut": "from('memberships').select('member_role')" not in ui,
    "meeting records persist locally": "localStorage.setItem('maaref_ai_meetings'" in ui,
    "meeting cannot end before it starts": "if(!activeMeeting)" in ui,
    "active meeting cannot be silently replaced": "يوجد اجتماع جارٍ بالفعل" in ui,
    "meeting duration is recorded": "duration:mins+' دقيقة و'+secs+' ثانية'" in ui,
    "activity log persists locally": "localStorage.setItem('maaref_ai_activity'" in ui,
    "team search and category filter share one renderer": "$('staffSearch').addEventListener('input',renderTeam)" in ui,
    "local chat explicitly disclaims live AI": "ليست ردًا مولدًا من نموذج ذكاء اصطناعي حي" in ui,
}

# Secret values must remain server-side; the browser may only call the authenticated function.
forbidden = ("SUPABASE_SERVICE_ROLE_KEY", "OPENAI_API_KEY", "sk-proj-")
checks["no server secrets embedded in workforce preview"] = not any(token in ui for token in forbidden)

failed = [name for name, ok in checks.items() if not ok]
for name, ok in checks.items():
    print(("PASS" if ok else "FAIL") + " - " + name)
if failed:
    print(f"\n{len(failed)} safety check(s) failed.", file=sys.stderr)
    sys.exit(1)
print(f"\nAll {len(checks)} AI workforce safety checks passed.")
