import { createClient } from "npm:@supabase/supabase-js@2.119.2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization") ?? "";
  const token = authorization.replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "تسجيل الدخول مطلوب." }, 401);

  const url = Deno.env.get("SUPABASE_URL") ?? "";
  let publishableKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  try {
    const keyMap = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}");
    publishableKey = keyMap.default ?? publishableKey;
  } catch { /* keep legacy anon key fallback */ }
  if (!url || !publishableKey) return json({ error: "إعدادات اتصال Supabase غير مكتملة." }, 503);

  const db = createClient(url, publishableKey, {
    db: { schema: "qafla" },
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: authData, error: authError } = await db.auth.getUser(token);
  if (authError || !authData.user) return json({ error: "جلسة الدخول غير صالحة." }, 401);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "بيانات الطلب غير صحيحة." }, 400); }
  const tenantId = String(body.tenant_id ?? "");
  const conversationId = String(body.conversation_id ?? "");
  const messageText = String(body.body ?? "").trim();
  if (!tenantId || !conversationId || !messageText || messageText.length > 4096) {
    return json({ error: "حدد المحادثة واكتب رسالة لا تتجاوز 4096 حرفاً." }, 400);
  }

  const { data: membership, error: membershipError } = await db.from("tenant_members")
    .select("member_role,status").eq("tenant_id", tenantId).eq("user_id", authData.user.id).eq("status", "active").maybeSingle();
  if (membershipError || !membership || !["owner", "admin", "manager", "sales"].includes(membership.member_role)) {
    return json({ error: "ليس لديك صلاحية إرسال الرسائل من هذا النشاط." }, 403);
  }

  const { data: conversation, error: conversationError } = await db.from("conversations")
    .select("id,tenant_id,external_thread_id,status,channel_id,customers(phone),channels(id,provider,external_account_id,credential_ref,connection_status)")
    .eq("tenant_id", tenantId).eq("id", conversationId).maybeSingle();
  if (conversationError || !conversation) return json({ error: "المحادثة غير موجودة أو لا يمكن الوصول إليها." }, 404);
  if (!conversation.channel_id || !conversation.channels) return json({ error: "هذه محادثة يدوية ولا ترتبط بقناة إرسال خارجية." }, 409);
  if (conversation.channels.provider === "whatsapp") {
    const { data: lastInbound, error: inboundError } = await db.from("messages").select("created_at")
      .eq("tenant_id", tenantId).eq("conversation_id", conversationId).eq("direction", "inbound")
      .order("created_at", { ascending: false }).limit(1).maybeSingle();
    if (inboundError) return json({ error: "تعذر التحقق من نافذة مراسلة واتساب." }, 500);
    if (!lastInbound || Date.now() - new Date(lastInbound.created_at).getTime() > 24 * 60 * 60 * 1000) {
      return json({ error: "انتهت نافذة خدمة واتساب البالغة 24 ساعة. استخدم قالب رسالة معتمدًا من Meta لبدء محادثة جديدة." }, 409);
    }
  }
  const channel = conversation.channels;
  if (channel.connection_status !== "connected") return json({ error: "القناة غير متصلة بعد. أكمل إعداد Meta أولاً." }, 409);
  if (!channel.credential_ref) return json({ error: "لم يتم تحديد اسم سرّ الوصول لهذه القناة." }, 409);

  const accessToken = Deno.env.get(channel.credential_ref);
  if (!accessToken) return json({ error: `سر القناة غير موجود في Edge Function Secrets: ${channel.credential_ref}` }, 503);

  const graphVersion = Deno.env.get("META_GRAPH_VERSION") ?? "v27.0";
  let endpoint = "";
  let payload: any = {};

  if (channel.provider === "whatsapp") {
    const recipient = String(conversation.external_thread_id ?? conversation.customers?.phone ?? "").replace(/\D/g, "");
    if (!recipient) return json({ error: "لا يوجد رقم واتساب صالح لهذا العميل." }, 422);
    endpoint = `https://graph.facebook.com/${graphVersion}/${channel.external_account_id}/messages`;
    payload = { messaging_product: "whatsapp", recipient_type: "individual", to: recipient, type: "text", text: { preview_url: false, body: messageText } };
  } else if (channel.provider === "instagram" || channel.provider === "messenger") {
    if (!conversation.external_thread_id) return json({ error: "معرّف المحادثة الخارجي غير موجود." }, 422);
    endpoint = `https://graph.facebook.com/${graphVersion}/${channel.external_account_id}/messages`;
    payload = { recipient: { id: conversation.external_thread_id }, message: { text: messageText }, messaging_type: "RESPONSE" };
  } else {
    return json({ error: "نوع القناة غير مدعوم." }, 422);
  }

  const response = await fetch(endpoint, {
    method: "POST",
    headers: { Authorization: `Bearer ${accessToken}`, "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  const result = await response.json().catch(() => ({}));
  if (!response.ok) {
    console.error("Meta send failed", { provider: channel.provider, status: response.status, error: result.error?.message });
    return json({ error: result.error?.message ?? "فشل إرسال الرسالة عبر Meta." }, response.status >= 400 && response.status < 500 ? 422 : 502);
  }

  const providerMessageId = result.messages?.[0]?.id ?? result.message_id ?? null;
  const { error: insertError } = await db.from("messages").insert({
    tenant_id: tenantId,
    conversation_id: conversationId,
    direction: "outbound",
    content_type: "text",
    body: messageText,
    provider_message_id: providerMessageId,
    delivery_status: "sent",
    metadata: { provider: channel.provider, provider_message_id: providerMessageId },
  });
  if (insertError) {
    console.error("Message was sent but local log insert failed", insertError);
    return json({ sent: true, logged: false, warning: "أُرسلت الرسالة لكن تعذر تسجيلها محلياً." }, 200);
  }

  await db.from("conversations").update({ last_message_at: new Date().toISOString(), updated_at: new Date().toISOString() })
    .eq("tenant_id", tenantId).eq("id", conversationId);
  return json({ sent: true, logged: true, provider: channel.provider, provider_message_id: providerMessageId });
});
