import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return Response.json({ error: "Method not allowed" }, { status: 405, headers: cors });

  try {
    const authHeader = req.headers.get("Authorization") || "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    if (!token) return Response.json({ error: "Authentication required" }, { status: 401, headers: cors });

    const url = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authClient = createClient(url, anonKey, { global: { headers: { Authorization: `Bearer ${token}` } }, auth: { persistSession: false } });
    const { data: authData, error: authError } = await authClient.auth.getUser(token);
    if (authError || !authData.user) return Response.json({ error: "Invalid session" }, { status: 401, headers: cors });

    const db = createClient(url, serviceKey, { auth: { persistSession: false } });
    const { data: owner } = await db.from("platform_admins").select("user_id").eq("user_id", authData.user.id).maybeSingle();
    if (!owner) return Response.json({ error: "Platform owner access required" }, { status: 403, headers: cors });

    const body = await req.json();
    const fullName = String(body.full_name || "").trim();
    const email = String(body.email || "").trim().toLowerCase();
    const password = String(body.temporary_password || "");
    if (fullName.length < 2 || fullName.length > 120) return Response.json({ error: "اكتب اسمًا صحيحًا للسفير." }, { status: 400, headers: cors });
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return Response.json({ error: "البريد الإلكتروني غير صحيح." }, { status: 400, headers: cors });
    if (password.length < 10) return Response.json({ error: "كلمة المرور المؤقتة يجب أن تكون 10 أحرف على الأقل." }, { status: 400, headers: cors });

    const { data: created, error: createError } = await db.auth.admin.createUser({
      email, password, email_confirm: true,
      user_metadata: { full_name: fullName, maaref_role: "ambassador", maaref_must_change_password: true },
    });
    if (createError || !created.user) throw createError || new Error("User creation failed");

    const { error: ambassadorError } = await db.from("maaref_ambassadors").insert({
      user_id: created.user.id, full_name: fullName, status: "active", created_by: authData.user.id,
    });
    if (ambassadorError) {
      await db.auth.admin.deleteUser(created.user.id);
      throw ambassadorError;
    }
    return Response.json({ success: true, user_id: created.user.id, email, full_name: fullName }, { headers: cors });
  } catch (error) {
    console.error("admin-create-ambassador failed", error);
    return Response.json({ error: error?.message || "تعذر إنشاء حساب السفير." }, { status: 400, headers: cors });
  }
});
