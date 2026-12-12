import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...corsHeaders, "Content-Type": "application/json" },
});
function getSecretKey() {
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}").default ?? null; }
  catch { return null; }
}
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const authorization = req.headers.get("Authorization");
  const url = Deno.env.get("SUPABASE_URL");
  let anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!anonKey) {
    try { anonKey = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}").default; }
    catch { anonKey = undefined; }
  }
  const secretKey = getSecretKey();
  if (!authorization?.startsWith("Bearer ") || !url || !anonKey || !secretKey) {
    return json({ error: "unauthorized_or_server_configuration_missing" }, 401);
  }
  const userClient = createClient(url, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const token = authorization.slice(7);
  const { data: authData, error: authError } = await userClient.auth.getUser(token);
  if (authError || !authData.user) return json({ error: "invalid_session" }, 401);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "invalid_json" }, 400); }
  const tenantId = typeof body.tenant_id === "string" ? body.tenant_id : "";
  const actionType = typeof body.action_type === "string" ? body.action_type : "";
  const title = typeof body.title === "string" ? body.title.slice(0, 180) : actionType;
  const details = body.details && typeof body.details === "object" ? body.details : {};
  const proposedAction = body.proposed_action && typeof body.proposed_action === "object" ? body.proposed_action : {};
  if (!tenantId || !actionType || actionType.length > 80) return json({ error: "tenant_id_and_action_type_required" }, 400);

  const admin = createClient(url, secretKey, {
    db: { schema: "qafla" }, auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: membership, error: memberError } = await admin.from("tenant_members")
    .select("member_role,status").eq("tenant_id", tenantId).eq("user_id", authData.user.id).maybeSingle();
  if (memberError || !membership || membership.status !== "active" ||
      !["owner", "admin", "manager", "sales"].includes(membership.member_role)) {
    return json({ error: "tenant_access_denied" }, 403);
  }

  const { data: settings } = await admin.from("ai_agent_settings")
    .select("enabled,negotiation_limits,human_approval_actions").eq("tenant_id", tenantId).maybeSingle();
  const limits = settings?.negotiation_limits ?? {};
  const approvalActions = settings?.human_approval_actions ?? [
    "exceptional_discount", "final_booking", "payment", "refund", "contract_change", "sensitive_complaint",
  ];
  if (settings?.enabled === false) {
    await admin.from("ai_action_log").insert({
      tenant_id: tenantId, actor_type: "system", action_type: actionType,
      summary: "تم إيقاف طلب الوكيل: " + title, details, outcome: "denied",
    });
    return json({ decision: "deny", reason: "ai_agent_disabled" });
  }

  const routineActions = new Set([
    "faq_reply", "search_providers", "compare_offers", "draft_quote",
    "create_followup", "record_customer_note", "classify_lead", "summarize_conversation",
  ]);
  let decision: "allow" | "needs_approval" | "deny" = "needs_approval";
  let reason = "unknown_or_sensitive_action";
  const discount = Number((proposedAction as Record<string, unknown>).discount_percent ?? 0);
  if (routineActions.has(actionType)) {
    decision = "allow"; reason = "routine_action";
  } else if (actionType === "price_commitment") {
    const ceiling = Number(limits.discount_max_percent ?? 0);
    if (limits.allow_price_commitment === true && Number.isFinite(discount) && discount >= 0 && discount <= ceiling) {
      decision = "allow"; reason = "within_approved_price_limits";
    } else { reason = "price_outside_approved_limits"; }
  } else if (actionType === "schedule_commitment" && limits.allow_schedule_commitment === true) {
    decision = "allow"; reason = "within_approved_schedule_permission";
  } else if (actionType === "create_booking" && limits.allow_booking_without_confirmation === true) {
    decision = "allow"; reason = "booking_permission_enabled";
  } else if (approvalActions.includes(actionType)) {
    reason = "human_approval_required";
  }

  if (decision === "needs_approval") {
    const { data: approval, error: approvalError } = await admin.from("ai_approval_requests").insert({
      tenant_id: tenantId, action_type: actionType, title, details, proposed_action: proposedAction,
      requested_by: authData.user.id, status: "pending",
    }).select("id").single();
    if (approvalError) return json({ error: "approval_request_failed" }, 500);
    await admin.from("ai_action_log").insert({
      tenant_id: tenantId, actor_type: "ai", action_type: actionType,
      summary: "طلب موافقة بشرية: " + title, details: { ...details, approval_id: approval.id },
      outcome: "needs_approval",
    });
    return json({ decision, reason, approval_id: approval.id });
  }
  await admin.from("ai_action_log").insert({
    tenant_id: tenantId, actor_type: "ai", action_type: actionType,
    summary: (decision === "allow" ? "اجتاز فحص الصلاحيات: " : "تم رفض الإجراء: ") + title,
    details, outcome: decision,
  });
  return json({ decision, reason, note: "This endpoint evaluates permissions only; it does not execute the requested business action." });
});
