import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

function extractText(data: any): string {
  for (const item of data.output ?? []) {
    if (item.type !== "message") continue;
    for (const part of item.content ?? []) {
      if (part.type === "output_text" && part.text) return String(part.text).trim();
    }
  }
  return "";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "Authentication required" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const openAiKey = Deno.env.get("OPENAI_API_KEY");
  const model = Deno.env.get("OPENAI_MODEL");
  if (!supabaseUrl || !anonKey || !serviceRoleKey || !openAiKey?.trim() || !model?.trim()) {
    return json({ error: "المفاوض الذكي غير مكتمل الإعداد لدى إدارة المنصة. يلزم ضبط مفاتيح OpenAI وSupabase.", code: "ai_not_configured" }, 503);
  }

  const authClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await authClient.auth.getUser();
  const user = authData?.user;
  if (authError || !user) return json({ error: "Invalid or expired session" }, 401);

  let payload: any;
  try { payload = await req.json(); } catch { return json({ error: "Invalid JSON body" }, 400); }
  const sessionId = String(payload?.session_id ?? "");
  const message = String(payload?.message ?? "").trim();
  const share = payload?.share_with_other_party === true;
  if (!sessionId || !message || message.length > 4000) {
    return json({ error: "A session ID and a message of 1–4000 characters are required." }, 400);
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: session, error: sessionError } = await admin
    .from("negotiation_sessions")
    .select("id,request_id,offer_id,customer_organization_id,provider_organization_id,status")
    .eq("id", sessionId)
    .maybeSingle();
  if (sessionError || !session) return json({ error: "Negotiation session not found" }, 404);
  if (["agreed", "cancelled"].includes(session.status)) {
    return json({ error: "This negotiation is already closed." }, 409);
  }

  const { data: membership, error: membershipError } = await admin
    .from("memberships")
    .select("organization_id,member_role,organizations(name,account_type,specialties)")
    .eq("user_id", user.id)
    .in("organization_id", [session.customer_organization_id, session.provider_organization_id]);
  if (membershipError) return json({ error: "Could not verify your organization access." }, 500);
  const isCustomer = (membership ?? []).some((m: any) => m.organization_id === session.customer_organization_id);
  const isProvider = (membership ?? []).some((m: any) => m.organization_id === session.provider_organization_id);
  if (!isCustomer && !isProvider) return json({ error: "You are not a participant in this negotiation." }, 403);
  if (isCustomer && isProvider) return json({ error: "A single user cannot act for both parties." }, 403);

  const { data: aiAllowed, error: rateLimitError } = await admin.rpc("consume_maaref_ai_rate_limit", {
    p_user_id: user.id, p_action: "ai-negotiator", p_limit: 20, p_window_seconds: 60,
  });
  if (rateLimitError) {
    console.error("Negotiation AI rate limiter unavailable", rateLimitError.message);
    return json({ error: "خدمة المفاوض متوقفة مؤقتًا لحماية الحساب والتكلفة. حاول بعد قليل.", code: "ai_rate_limiter_unavailable" }, 503);
  }
  if (aiAllowed !== true) return json({ error: "وصلت للحد المؤقت لاستخدام المفاوض الذكي. حاول بعد دقيقة.", code: "ai_rate_limited" }, 429);

  const senderType = isCustomer ? "customer" : "provider";
  const { data: request } = await admin
    .from("service_requests")
    .select("title,details,city,budget_min,budget_max,status")
    .eq("id", session.request_id)
    .maybeSingle();
  const { data: offer } = await admin
    .from("offers")
    .select("price,details,estimated_days,status")
    .eq("id", session.offer_id)
    .maybeSingle();

  // Private messages from the other participant are intentionally excluded from AI context.
  const { data: history, error: historyError } = await admin
    .from("negotiation_messages")
    .select("sender_type,sender_user_id,audience,body,created_at")
    .eq("session_id", sessionId)
    .or(`audience.eq.both,audience.eq.${senderType}_only,sender_user_id.eq.${user.id}`)
    .order("created_at", { ascending: false })
    .limit(16);
  if (historyError) return json({ error: "Could not load negotiation history." }, 500);

  const { error: insertError } = await admin.from("negotiation_messages").insert({
    session_id: sessionId,
    sender_type: senderType,
    sender_user_id: user.id,
    body: message,
    audience: share ? "both" : `${senderType}_only`,
  });
  if (insertError) return json({ error: "Could not save your message." }, 500);

  const conversation = (history ?? []).reverse().map((m: any) => ({
    role: m.sender_type === "ai" ? "assistant" : "user",
    content: m.body,
  }));
  conversation.push({ role: "user", content: message });

  const participantSectors = (membership ?? []).map((m:any)=>({side:m.organization_id===session.customer_organization_id?"customer":"provider",name:m.organizations?.name,sector:m.organizations?.account_type,specialties:m.organizations?.specialties??[]}));
  const instructions = `أنت المفاوض الذكي المتخصص داخل منصة المعارف المصرية.
خصص مساعدتك حسب قطاع مقدم الخدمة: مهني/صنايعي، ورشة، شركة، مقاول، مصنع، مورد، مطعم أو شركة توصيل. راعِ طبيعة القطاع في أسئلة المواصفات والكميات والجودة والضمان والمدة والتسليم.
سياق أطراف التفاوض: ${JSON.stringify(participantSectors)}
مهمة العميل: التأكد من أن العرض يطابق احتياجه، وأن السعر والمدة والمواصفات والضمان واضحة.
مهمة مقدم الخدمة: صياغة عرض قابل للتنفيذ، وتوضيح ما يشمله السعر والاستثناءات والجدول الزمني.
السياق الفعلي للطلب والعرض: ${JSON.stringify({ request, offer })}
تحدث بالعربية المصرية الواضحة. لا تخترع أسعارًا أو بيانات أو شروطًا لم يذكرها الأطراف.
لا تغيّر العرض أو السعر أو مدة التنفيذ بنفسك، ولا تعتبر أي اقتراح اتفاقًا نهائيًا.
اسأل سؤالًا واحدًا محددًا كل مرة إذا كانت هناك معلومة ناقصة. لخّص نقاط الاتفاق والاختلاف بوضوح.
لا تمنح موافقة نيابة عن العميل أو مقدم الخدمة، ولا تنشئ التزامًا ماليًا. الاتفاق لا يصبح ملزمًا إلا عبر موافقة مستقلة من الطرفين على الشروط النهائية.
قد تكون بعض رسائل السياق خاصة بأحد الأطراف؛ لا تكشف أو تلمّح إلى أي معلومة خاصة لم يتم مشاركتها.
أجب بإيجاز وبأسلوب مهني وودود.`;

  try {
    const response = await fetch("https://api.openai.com/v1/responses", {
      method: "POST",
      headers: { Authorization: `Bearer ${openAiKey}`, "Content-Type": "application/json" },
      signal: AbortSignal.timeout(25000),
      body: JSON.stringify({
        model,
        instructions,
        input: conversation,
        max_output_tokens: 350,
        store: false,
      }),
    });
    const result = await response.json();
    if (!response.ok) {
      const providerCode = String(result?.error?.code ?? result?.error?.type ?? "unknown");
      console.error("OpenAI negotiation request failed", { status: response.status, error_type: result?.error?.type ?? "unknown", error_code: providerCode });
      if (response.status === 401 || providerCode === "invalid_api_key") {
        return json({ error: "مفتاح OpenAI غير صحيح أو منتهي؛ تم حفظ رسالتك ولم يكتمل رد المفاوض. حدّث OPENAI_API_KEY في Supabase Secrets.", code: "ai_key_invalid" }, 503);
      }
      if (response.status === 429) {
        return json({ error: "رصيد أو حد استخدام OpenAI غير كافٍ؛ تم حفظ رسالتك ولم يكتمل رد المفاوض.", code: "ai_quota_or_rate_limit" }, 503);
      }
      if (providerCode === "model_not_found" || response.status === 404) {
        return json({ error: "اسم نموذج OpenAI غير صحيح؛ راجع OPENAI_MODEL. تم حفظ رسالتك.", code: "ai_model_invalid" }, 503);
      }
      return json({ error: "خدمة OpenAI غير متاحة مؤقتًا؛ تم حفظ رسالتك. راجع سجل الوظيفة.", code: "ai_provider_error" }, 503);
    }
    const reply = extractText(result);
    if (!reply) return json({ error: "The AI returned an empty response. Your message was saved." }, 502);

    const { error: replyError } = await admin.from("negotiation_messages").insert({
      session_id: sessionId,
      sender_type: "ai",
      sender_user_id: share ? null : user.id,
      body: reply.slice(0, 3500),
      audience: share ? "both" : `${senderType}_only`,
    });
    if (replyError) return json({ error: "The AI replied but the response could not be saved." }, 500);

    await admin.from("negotiation_sessions")
      .update({ updated_at: new Date().toISOString() })
      .eq("id", sessionId);

    // Record metadata only; the conversation text remains in the protected negotiation thread.
    const { error: auditError } = await admin.from("ai_action_log").insert({
      actor_user_id: user.id,
      source: "ai-negotiator",
      action_key: "negotiation.reply",
      action_label: "رد المفاوض الذكي",
      status: "completed",
      risk_level: "medium",
      requires_approval: false,
      summary: "تم إنشاء رد تفاوضي إرشادي؛ لا يمثل موافقة أو اتفاقًا ملزمًا.",
      metadata: { session_id: sessionId, shared_with_other_party: share },
      completed_at: new Date().toISOString(),
    });
    if (auditError) console.error("Negotiation audit insert failed", auditError.message);

    return json({ success: true, reply, shared_with_other_party: share });
  } catch (error) {
    console.error("Negotiation function failed", error);
    return json({ error: "The AI negotiator is temporarily unavailable. Your message was saved." }, 502);
  }
});
