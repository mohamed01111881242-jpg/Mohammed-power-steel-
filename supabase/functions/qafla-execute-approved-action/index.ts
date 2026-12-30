import { createClient } from "npm:@supabase/supabase-js@2.119.2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization") ?? "";
  const jwt = authorization.replace(/^Bearer\s+/i, "");
  if (!jwt) return json({ error: "تسجيل الدخول مطلوب." }, 401);

  const url = Deno.env.get("SUPABASE_URL") ?? "";
  let key = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  try { key = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}").default ?? key; } catch { /* fallback */ }
  if (!url || !key) return json({ error: "إعدادات Supabase غير مكتملة." }, 503);

  const db = createClient(url, key, {
    db: { schema: "qafla" },
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await db.auth.getUser(jwt);
  if (authError || !authData.user) return json({ error: "جلسة الدخول غير صالحة." }, 401);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "بيانات الطلب غير صحيحة." }, 400); }
  const approvalId = String(body.approval_id ?? "");
  if (!approvalId) return json({ error: "رقم الموافقة مطلوب." }, 400);

  const { data: approval, error: approvalError } = await db.from("ai_approval_requests")
    .select("id,tenant_id,status,reviewed_by,proposed_action,execution_status")
    .eq("id", approvalId).maybeSingle();
  if (approvalError || !approval) return json({ error: "طلب الموافقة غير موجود." }, 404);
  if (approval.status !== "approved") return json({ error: "يجب تسجيل الموافقة البشرية أولاً." }, 409);
  if (approval.reviewed_by !== authData.user.id) return json({ error: "تنفيذ هذا الطلب متاح للشخص الذي سجّل الموافقة فقط." }, 403);

  const { data: membership } = await db.from("tenant_members").select("member_role,status")
    .eq("tenant_id", approval.tenant_id).eq("user_id", authData.user.id).eq("status", "active").maybeSingle();
  if (!membership || !["owner", "admin", "manager"].includes(membership.member_role)) {
    return json({ error: "صلاحية تنفيذ الموافقات متاحة للمالك والمدير فقط." }, 403);
  }

  const proposed = approval.proposed_action ?? {};
  if (proposed.type !== "send_message") {
    return json({ executed: false, supported: false, reason: "هذا النوع من الإجراءات يحتاج منفذ أعمال منفصل." }, 200);
  }
  if (approval.execution_status === "executed") return json({ executed: true, already_executed: true });
  if (!["pending", "failed"].includes(approval.execution_status)) {
    return json({ error: "حالة التنفيذ الحالية لا تسمح بالتنفيذ أو إعادة المحاولة." }, 409);
  }

  const { data: claimed, error: claimError } = await db.from("ai_approval_requests")
    .update({ execution_status: "executing", execution_error: null })
    .eq("id", approvalId).eq("tenant_id", approval.tenant_id).eq("status", "approved")
    .in("execution_status", ["pending", "failed"]).select("id").maybeSingle();
  if (claimError || !claimed) return json({ error: "تم بدء التنفيذ من جلسة أخرى أو تعذر حجز الإجراء." }, 409);

  const fail = async (message: string) => {
    await db.from("ai_approval_requests").update({ execution_status: "failed", execution_error: message.slice(0, 800) })
      .eq("id", approvalId).eq("tenant_id", approval.tenant_id).eq("execution_status", "executing");
    await db.from("ai_action_log").insert({ tenant_id: approval.tenant_id, actor_type: "system",
      action_type: "approved_action_execution", summary: "تعذر تنفيذ رد تمت الموافقة عليه",
      details: { approval_id: approvalId }, outcome: "failed" });
    return json({ executed: false, error: message }, 422);
  };

  const conversationId = String(proposed.conversation_id ?? "");
  const messageText = String(proposed.reply ?? "").trim();
  if (!conversationId || !messageText || messageText.length > 1500) return await fail("بيانات الرد المقترح غير مكتملة.");

  const { data: conversation, error: conversationError } = await db.from("conversations")
    .select("id,tenant_id,external_thread_id,customers(phone),channels(id,provider,external_account_id,credential_ref,connection_status)")
    .eq("tenant_id", approval.tenant_id).eq("id", conversationId).maybeSingle();
  if (conversationError || !conversation?.channels) return await fail("المحادثة أو قناة الإرسال غير موجودة.");
  const channel = conversation.channels;
  if (channel.provider === "whatsapp") {
    const { data: lastInbound, error: inboundError } = await db.from("messages").select("created_at")
      .eq("tenant_id", approval.tenant_id).eq("conversation_id", conversationId).eq("direction", "inbound")
      .order("created_at", { ascending: false }).limit(1).maybeSingle();
    if (inboundError) return await fail("تعذر التحقق من نافذة مراسلة واتساب.");
    if (!lastInbound || Date.now() - new Date(lastInbound.created_at).getTime() > 24 * 60 * 60 * 1000) {
      return await fail("انتهت نافذة خدمة واتساب البالغة 24 ساعة. استخدم قالب رسالة معتمدًا من Meta.");
    }
  }
  if (channel.connection_status !== "connected" || !channel.credential_ref) return await fail("القناة غير متصلة أو لم يتم تحديد رمز الوصول.");
  const accessToken = Deno.env.get(channel.credential_ref);
  if (!accessToken) return await fail("رمز الوصول غير موجود في Supabase Edge Function Secrets: " + channel.credential_ref);

  const version = Deno.env.get("META_GRAPH_VERSION") ?? "v27.0";
  let endpoint = "", payload: any = {};
  if (channel.provider === "whatsapp") {
    const to = String(conversation.external_thread_id ?? conversation.customers?.phone ?? "").replace(/\D/g, "");
    if (!to) return await fail("رقم واتساب العميل غير صالح.");
    endpoint = `https://graph.facebook.com/${version}/${channel.external_account_id}/messages`;
    payload = { messaging_product: "whatsapp", recipient_type: "individual", to, type: "text", text: { preview_url: false, body: messageText } };
  } else if (channel.provider === "instagram" || channel.provider === "messenger") {
    if (!conversation.external_thread_id) return await fail("معرّف المحادثة الخارجي غير موجود.");
    endpoint = `https://graph.facebook.com/${version}/${channel.external_account_id}/messages`;
    payload = { recipient: { id: conversation.external_thread_id }, message: { text: messageText }, messaging_type: "RESPONSE" };
  } else {
    return await fail("نوع القناة غير مدعوم.");
  }

  const response = await fetch(endpoint, {
    method: "POST",
    headers: { Authorization: `Bearer ${accessToken}`, "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  const result = await response.json().catch(() => ({}));
  if (!response.ok) return await fail(result.error?.message ?? "رفضت Meta إرسال الرسالة.");

  const providerMessageId = result.messages?.[0]?.id ?? result.message_id ?? null;
  const { error: messageError } = await db.from("messages").insert({
    tenant_id: approval.tenant_id, conversation_id: conversationId, direction: "outbound",
    content_type: "text", body: messageText, provider_message_id: providerMessageId,
    delivery_status: "sent", metadata: { provider: channel.provider, provider_message_id: providerMessageId, approved_action_id: approvalId },
  });
  await db.from("conversations").update({ last_message_at: new Date().toISOString(), updated_at: new Date().toISOString() })
    .eq("tenant_id", approval.tenant_id).eq("id", conversationId);
  const { error: doneError } = await db.from("ai_approval_requests").update({
    execution_status: "executed", executed_at: new Date().toISOString(),
    execution_error: messageError ? "أُرسلت الرسالة لكن تعذر تسجيلها في سجل المحادثة." : null,
  }).eq("id", approvalId).eq("tenant_id", approval.tenant_id).eq("execution_status", "executing");
  await db.from("ai_action_log").insert({ tenant_id: approval.tenant_id, actor_type: "system",
    action_type: "approved_action_execution", summary: "تم تنفيذ رد وافق عليه المسؤول",
    details: { approval_id: approvalId, conversation_id: conversationId, provider: channel.provider },
    outcome: doneError ? "sent_but_status_update_failed" : "executed" });
  return json({ executed: true, logged: !messageError, status_recorded: !doneError, provider: channel.provider });
});
