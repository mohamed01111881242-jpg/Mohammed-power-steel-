import { createClient } from "npm:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://mohamed01111881242-jpg.github.io",
  "https://maaref.pages.dev",
]);

const corsHeaders = {
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};

const responseHeaders = (origin: string | null) => ({
  ...corsHeaders,
  "Access-Control-Allow-Origin": origin && allowedOrigins.has(origin) ? origin : "null",
});

const json = (body: unknown, status = 200, headers: Record<string, string> = corsHeaders) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...headers, "Content-Type": "application/json" },
  });

const allowedActions = new Set(["agents", "tasks", "chat", "create_task", "update_task_status", "create_meeting", "start_meeting", "complete_meeting"]);

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin");
  const headers = responseHeaders(origin);
  const respond = (body: unknown, status = 200) => json(body, status, headers);
  if (req.method === "OPTIONS") return new Response("ok", { headers });
  if (req.method !== "POST") return respond({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization") ?? "";
  if (!/^Bearer\s+\S+/i.test(authorization)) return respond({ error: "Authentication required" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!supabaseUrl || !anonKey) return respond({ error: "Supabase function environment is incomplete" }, 503);

  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: authData, error: authError } = await supabase.auth.getUser();
  const user = authData?.user;
  if (authError || !user) return respond({ error: "Invalid or expired session" }, 401);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return respond({ error: "Invalid JSON body" }, 400);
  }

  const action = String(body.action ?? "");
  if (!allowedActions.has(action)) return respond({ error: "Unsupported action" }, 400);

  // Only the immutable platform owner may use the internal AI workforce.
  // Organization owners and delegated platform staff are not platform owners.
  const { data: isPlatformOwner, error: ownerCheckError } = await supabase.rpc("is_platform_owner");
  if (ownerCheckError) return respond({ error: "Could not verify platform owner access" }, 500);
  if (isPlatformOwner !== true) return respond({ error: "Platform owner access required" }, 403);

  // Fail closed until every mutating path is backed by reviewed transactional RPCs.
  // Keep this hard-disabled in code; an environment flag alone must not bypass the review.
  const transactionalWritesReady = false;
  const mutatingActions = new Set(["create_task", "update_task_status", "create_meeting", "start_meeting", "complete_meeting"]);
  if (mutatingActions.has(action) && !transactionalWritesReady) {
    return respond({
      success: false,
      code: "transactional_writes_not_ready",
      error: "عمليات إنشاء وتعديل المهام والاجتماعات متوقفة مؤقتًا حتى اكتمال المعاملات الذرّية واختبارها.",
    }, 503);
  }

  if (action === "agents") {
    const { data, error } = await supabase
      .from("maaref_ai_agents")
      .select("agent_key,display_name,role_title,description,capabilities,restrictions,is_enabled")
      .eq("is_enabled", true)
      .order("display_name");
    if (error) return respond({ error: "Could not load the workforce. Apply the reviewed workforce schema first." }, 503);
    return respond({ success: true, agents: data ?? [] });
  }

  if (action === "tasks") {
    const { data, error } = await supabase.from("maaref_ai_tasks")
      .select("id,assigned_agent_key,title,description,priority,status,created_at,updated_at")
      .order("created_at", { ascending: false }).limit(100);
    if (error) return respond({ error: "Could not load tasks. Apply the reviewed workforce schema first." }, 503);
    return respond({ success: true, tasks: data ?? [] });
  }

  if (action === "start_meeting") {
    const meetingId = String(body.meeting_id ?? "");
    if (!meetingId) return respond({ error: "Meeting ID is required" }, 400);
    const { data, error } = await supabase.from("maaref_ai_meetings")
      .update({ status: "in_progress", started_at: new Date().toISOString(), ended_at: null })
      .eq("id", meetingId).eq("status", "scheduled")
      .select("id,title,status,started_at").maybeSingle();
    if (error || !data) return respond({ error: "Meeting not found or it has already started or ended" }, 409);
    const { error: auditError } = await supabase.from("maaref_ai_audit_log").insert({
      actor_user_id: user.id, action: "meeting.started", target_type: "meeting", target_id: meetingId,
    });
    if (auditError) return respond({ success: false, started: true, audit_saved: false, meeting: data, error: "بدأ الاجتماع لكن تعذر حفظ سجل المراجعة؛ لا تكرر العملية وراجع سجل قاعدة البيانات." }, 500);
    return respond({ success: true, meeting: data });
  }

  if (action === "complete_meeting") {
    const meetingId = String(body.meeting_id ?? "");
    if (!meetingId) return respond({ error: "Meeting ID is required" }, 400);
    const { data, error } = await supabase.from("maaref_ai_meetings")
      .update({ status: "completed", ended_at: new Date().toISOString() })
      .eq("id", meetingId).eq("status", "in_progress")
      .select("id,title,status,started_at,ended_at").maybeSingle();
    if (error || !data) return respond({ error: "Meeting not found or it has not started or has already ended" }, 409);
    const { error: auditError } = await supabase.from("maaref_ai_audit_log").insert({
      actor_user_id: user.id, action: "meeting.completed", target_type: "meeting", target_id: meetingId,
    });
    if (auditError) return respond({ success: false, completed: true, audit_saved: false, meeting: data, error: "اكتمل الاجتماع لكن تعذر حفظ سجل المراجعة؛ لا تكرر العملية وراجع سجل قاعدة البيانات." }, 500);
    return respond({ success: true, meeting: data });
  }

  if (action === "create_task") {
    const agentKey = String(body.agent_key ?? "");
    const title = String(body.title ?? "").trim();
    const description = String(body.description ?? "").trim();
    const priority = String(body.priority ?? "normal");
    if (!agentKey || !title || title.length > 180 || description.length > 3000) {
      return respond({ error: "A valid employee, task title, and description are required" }, 400);
    }
    if (!["low", "normal", "high", "urgent"].includes(priority)) return respond({ error: "Invalid priority" }, 400);
    const { data: activeAgent, error: activeAgentError } = await supabase.from("maaref_ai_agents")
      .select("agent_key").eq("agent_key", agentKey).eq("is_enabled", true).maybeSingle();
    if (activeAgentError || !activeAgent) return respond({ error: "Employee not found or disabled" }, 404);
    const { data, error } = await supabase.from("maaref_ai_tasks").insert({
      assigned_agent_key: agentKey,
      title,
      description,
      priority,
      created_by: user.id,
      status: "queued",
    }).select("id,assigned_agent_key,title,description,priority,status,created_at").single();
    if (error) return respond({ error: "Could not create task. Confirm the workforce schema is installed and the employee exists." }, 503);
    const { error: auditError } = await supabase.from("maaref_ai_audit_log").insert({
      actor_user_id: user.id,
      agent_key: agentKey,
      action: "task.created",
      target_type: "task",
      target_id: data.id,
      details: { priority },
    });
    if (auditError) return respond({ success: false, created: true, audit_saved: false, task: data, error: "تم إنشاء المهمة لكن تعذر حفظ سجل المراجعة؛ لا تكرر الطلب." }, 500);
    return respond({ success: true, task: data }, 201);
  }

  if (action === "update_task_status") {
    const taskId = String(body.task_id ?? "");
    const expectedStatus = String(body.expected_status ?? "");
    const nextStatus = String(body.next_status ?? "");
    const transitions: Record<string, string[]> = {
      queued: ["in_progress", "blocked", "cancelled"],
      in_progress: ["needs_approval", "blocked", "cancelled"],
      needs_approval: ["completed", "in_progress", "blocked"],
      blocked: ["queued", "cancelled"],
    };
    if (!taskId || !transitions[expectedStatus]?.includes(nextStatus)) {
      return respond({ error: "Invalid task status transition" }, 400);
    }
    if (nextStatus === "completed" && body.confirm_completion !== true) {
      return respond({ error: "Owner confirmation is required to complete this task" }, 403);
    }
    const taskUpdate: Record<string, unknown> = {
      status: nextStatus,
      updated_at: new Date().toISOString(),
    };
    if (nextStatus === "completed") taskUpdate.approved_by = user.id;
    const { data, error } = await supabase.from("maaref_ai_tasks")
      .update(taskUpdate)
      .eq("id", taskId).eq("status", expectedStatus)
      .select("id,assigned_agent_key,title,status,priority,updated_at").maybeSingle();
    if (error || !data) return respond({ error: "Task not found or its status changed; refresh and try again" }, 409);
    const { error: auditError } = await supabase.from("maaref_ai_audit_log").insert({
      actor_user_id: user.id, agent_key: data.assigned_agent_key,
      action: "task.status_changed", target_type: "task", target_id: taskId,
      details: { from: expectedStatus, to: nextStatus },
    });
    if (auditError) return respond({ success: false, updated: true, audit_saved: false, task: data, error: "تم تحديث المهمة لكن تعذر حفظ سجل المراجعة؛ راجع السجل قبل أي إجراء آخر." }, 500);
    return respond({ success: true, task: data });
  }

  if (action === "create_meeting") {
    const title = String(body.title ?? "").trim();
    const agenda = Array.isArray(body.agenda) ? body.agenda.slice(0, 12).map((x) => String(x).slice(0, 300)) : [];
    const agentKeys = Array.isArray(body.agent_keys) ? [...new Set(body.agent_keys.map((x) => String(x)))].slice(0, 9) : [];
    if (!title || title.length > 180 || !agentKeys.length) {
      return respond({ error: "Meeting title and at least one employee are required" }, 400);
    }
    const { data: activeAgents, error: activeAgentsError } = await supabase.from("maaref_ai_agents")
      .select("agent_key").in("agent_key", agentKeys).eq("is_enabled", true);
    if (activeAgentsError || (activeAgents ?? []).length !== agentKeys.length) {
      return respond({ error: "One or more employees do not exist or are disabled" }, 400);
    }
    const { data: meeting, error } = await supabase.from("maaref_ai_meetings")
      .insert({ title, agenda, created_by: user.id, status: "scheduled" })
      .select("id,title,status,agenda,created_at").single();
    if (error || !meeting) return respond({ error: "Could not create meeting. Confirm the workforce schema is installed." }, 503);
    const participants = agentKeys.map((agent_key) => ({ meeting_id: meeting.id, agent_key, attendance_status: "invited" }));
    const { error: participantsError } = await supabase.from("maaref_ai_meeting_participants").insert(participants);
    if (participantsError) {
      const { error: rollbackError } = await supabase.from("maaref_ai_meetings").delete().eq("id", meeting.id);
      if (rollbackError) return respond({ success: false, partial: true, meeting_id: meeting.id, error: "تعذرت إضافة المشاركين وفشل التراجع عن إنشاء الاجتماع؛ يلزم تنظيف السجل يدويًا." }, 500);
      return respond({ error: "One or more employees could not be added to the meeting" }, 400);
    }
    const { error: auditError } = await supabase.from("maaref_ai_audit_log").insert({
      actor_user_id: user.id, action: "meeting.created", target_type: "meeting", target_id: meeting.id,
      details: { participants: agentKeys.length },
    });
    if (auditError) return respond({ success: false, created: true, audit_saved: false, meeting, error: "تم إنشاء الاجتماع لكن تعذر حفظ سجل المراجعة؛ لا تكرر الطلب." }, 500);
    return respond({ success: true, meeting }, 201);
  }

  const agentKey = String(body.agent_key ?? "");
  const message = String(body.message ?? "").trim();
  const conversationId = body.conversation_id ? String(body.conversation_id) : null;
  if (!agentKey || !message || message.length > 4000) return respond({ error: "Employee and message (1–4000 characters) are required" }, 400);

  const { data: agent, error: agentError } = await supabase
    .from("maaref_ai_agents")
    .select("agent_key,display_name,role_title,description,system_instructions,capabilities,restrictions,is_enabled")
    .eq("agent_key", agentKey)
    .eq("is_enabled", true)
    .maybeSingle();
  if (agentError || !agent) return respond({ error: "Employee not found or disabled" }, 404);

  let conversation: { id: string };
  if (conversationId) {
    const { data, error } = await supabase.from("maaref_ai_conversations")
      .select("id").eq("id", conversationId).eq("owner_user_id", user.id).eq("agent_key", agentKey).maybeSingle();
    if (error || !data) return respond({ error: "Conversation not found" }, 404);
    conversation = data;
  } else {
    const { data, error } = await supabase.from("maaref_ai_conversations")
      .insert({ owner_user_id: user.id, agent_key: agentKey, title: message.slice(0, 70) })
      .select("id").single();
    if (error || !data) return respond({ error: "Could not start conversation. Apply the reviewed workforce schema first." }, 503);
    conversation = data;
  }

  const { error: messageError } = await supabase.from("maaref_ai_messages").insert({
    conversation_id: conversation.id, sender_type: "owner", content: message,
  });
  if (messageError) return respond({ error: "Could not save your message" }, 500);

  const { data: history, error: historyError } = await supabase.from("maaref_ai_messages")
    .select("sender_type,content,created_at").eq("conversation_id", conversation.id)
    .order("created_at", { ascending: true }).limit(20);
  if (historyError) return respond({ error: "Could not load conversation history" }, 500);

  // Fail closed: never spend on provider inference unless an explicit server-side opt-in is configured.
  // This is not permission to enable paid usage; a separately reviewed spend ceiling is still required.
  if (Deno.env.get("MAAREF_AI_ENABLED") !== "true") {
    return respond({
      success: false,
      code: "ai_disabled",
      conversation_id: conversation.id,
      saved: true,
      error: "تم حفظ رسالتك. رد الموظف الذكي متوقف حاليًا لحماية التكلفة؛ يلزم اعتماد حد إنفاق يومي واختباره قبل التفعيل.",
    }, 503);
  }

  const openAiKey = Deno.env.get("OPENAI_API_KEY");
  const model = Deno.env.get("OPENAI_MODEL") ?? "gpt-5-mini";
  if (!openAiKey?.trim()) {
    return respond({
      success: false, code: "ai_provider_not_configured", conversation_id: conversation.id,
      saved: true,
      error: "تم حفظ رسالتك. لتفعيل رد الموظف الذكي أضف OPENAI_API_KEY إلى Supabase Edge Function Secrets.",
    }, 503);
  }

  const instructions = [
    "أنت موظف افتراضي محترف يعمل حصريًا لصالح مالك منصة المعارف.",
    "اسمك الوظيفي: " + agent.display_name + " — " + agent.role_title + ".",
    "وصف الدور: " + agent.description,
    "تعليمات الدور: " + agent.system_instructions,
    "المهام المسموحة: " + JSON.stringify(agent.capabilities),
    "الممنوعات: " + JSON.stringify(agent.restrictions),
    "تحدث بالعربية المصرية المهنية الواضحة. ابدأ بالحل العملي ولا تكثر الأسئلة.",
    "لا تدّع تنفيذ أي إجراء خارج المحادثة. لا تختلق أرقامًا أو بيانات أو نتائج.",
    "لا تطلب كلمات مرور أو مفاتيح سرية. لا تكشف بيانات مستخدمين.",
    "أي إجراء مالي أو أمني أو حذف أو نشر أو تغيير صلاحيات يحتاج موافقة صريحة من المالك.",
    "إذا احتجت بيانات من المنصة ولم تكن متاحة في السياق، قل بوضوح إنك تحتاج استعلامًا مصرحًا به.",
  ].join("\n");

  const input = (history ?? []).map((item) => ({
    role: item.sender_type === "owner" ? "user" : "assistant",
    content: item.content,
  }));

  try {
    const response = await fetch("https://api.openai.com/v1/responses", {
      method: "POST",
      headers: { Authorization: "Bearer " + openAiKey, "Content-Type": "application/json" },
      signal: AbortSignal.timeout(25000),
      body: JSON.stringify({ model, instructions, input, max_output_tokens: 650, store: false }),
    });
    const result = await response.json();
    if (!response.ok) {
      console.error("Maaref workforce provider error", { status: response.status, type: result?.error?.type, code: result?.error?.code });
      return respond({ success: false, code: "ai_provider_error", saved: true, conversation_id: conversation.id, error: "تم حفظ رسالتك لكن خدمة الذكاء الاصطناعي لم ترد. راجع مفتاح OpenAI وحدود الاستخدام وسجل الوظيفة." }, 503);
    }
    const reply = (result.output ?? []).flatMap((item: any) =>
      item.type === "message" ? (item.content ?? []).filter((part: any) => part.type === "output_text").map((part: any) => String(part.text ?? "")) : []
    ).join("\n").trim();
    if (!reply) return respond({ success: false, saved: true, conversation_id: conversation.id, error: "الموظف لم يرجع ردًا صالحًا." }, 502);

    const { error: saveReplyError } = await supabase.from("maaref_ai_messages").insert({
      conversation_id: conversation.id, sender_type: "agent", content: reply.slice(0, 6000),
    });
    if (saveReplyError) return respond({ success: false, saved: true, conversation_id: conversation.id, error: "وصل رد الموظف لكن تعذر حفظه." }, 500);

    const { error: conversationUpdateError } = await supabase.from("maaref_ai_conversations")
      .update({ updated_at: new Date().toISOString() }).eq("id", conversation.id);
    const { error: auditError } = await supabase.from("maaref_ai_audit_log").insert({
      actor_user_id: user.id, agent_key: agentKey, action: "conversation.reply",
      target_type: "conversation", target_id: conversation.id, details: { model },
    });
    if (conversationUpdateError || auditError) {
      return respond({ success: false, reply_saved: true, audit_saved: !auditError, conversation_id: conversation.id, reply, error: "وصل رد الموظف وحُفظ، لكن تعذر تحديث بيانات المحادثة أو سجل المراجعة بالكامل." }, 500);
    }
    return respond({ success: true, conversation_id: conversation.id, reply });
  } catch (error) {
    console.error("Maaref workforce request failed", error);
    return respond({ success: false, saved: true, conversation_id: conversation.id, error: "تعذر الاتصال بخدمة الموظف الذكي مؤقتًا." }, 502);
  }
});
