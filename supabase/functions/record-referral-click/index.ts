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
    const { referral_code, visitor_key } = await req.json();
    const code = String(referral_code || "").trim().toLowerCase();
    const visitor = String(visitor_key || "");
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(visitor)) {
      return Response.json({ error: "Invalid visitor key" }, { status: 400, headers: cors });
    }
    if (!/^[a-f0-9]{10,32}$/i.test(code)) {
      return Response.json({ error: "Invalid referral code" }, { status: 400, headers: cors });
    }

    const url = Deno.env.get("SUPABASE_URL")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const db = createClient(url, serviceKey, { auth: { persistSession: false } });

    const { data: group, error: groupError } = await db
      .from("maaref_ambassador_groups")
      .select("id,ambassador_user_id,name,is_active,maaref_ambassadors!inner(status)")
      .eq("referral_code", code)
      .eq("is_active", true)
      .eq("maaref_ambassadors.status", "active")
      .maybeSingle();
    if (groupError || !group) return Response.json({ error: "Referral link is unavailable" }, { status: 404, headers: cors });

    const now = new Date();
    const { data: existing } = await db.from("maaref_referral_clicks")
      .select("token")
      .eq("group_id", group.id)
      .eq("visitor_key", visitor)
      .is("used_by_user_id", null)
      .gt("expires_at", now.toISOString())
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle();
    if (existing?.token) {
      await db.from("maaref_referral_clicks").update({ last_seen_at: now.toISOString() })
        .eq("token", existing.token);
      return Response.json({ token: existing.token, group_name: group.name }, { headers: cors });
    }
    const token = crypto.randomUUID();
    const row = {
      token, group_id: group.id, ambassador_user_id: group.ambassador_user_id,
      visitor_key: visitor, used_by_user_id: null, created_at: now.toISOString(),
      last_seen_at: now.toISOString(), expires_at: new Date(now.getTime() + 30 * 86400000).toISOString(),
    };
    const { error: writeError } = await db.from("maaref_referral_clicks").insert(row);
    if (writeError) throw writeError;
    return Response.json({ token, group_name: group.name }, { headers: cors });
  } catch (error) {
    console.error("record-referral-click failed", error);
    return Response.json({ error: "Unable to record referral visit" }, { status: 500, headers: cors });
  }
});
