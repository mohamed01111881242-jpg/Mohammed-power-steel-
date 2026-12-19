// DNS TXT verification for a commercial tenant custom domain.
// Deploy as Supabase Edge Function: verify-commercial-domain.
// Required secrets: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return Response.json({ error: "Method not allowed" }, { status: 405, headers: cors });
  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) return Response.json({ error: "Authentication required" }, { status: 401, headers: cors });
    const { domain_id } = await req.json();
    if (typeof domain_id !== "string" || !/^[0-9a-f-]{36}$/i.test(domain_id)) {
      return Response.json({ error: "Invalid domain ID" }, { status: 400, headers: cors });
    }
    const url = Deno.env.get("SUPABASE_URL")!;
    const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const userClient = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
    const { data: userData, error: userError } = await userClient.auth.getUser();
    if (userError || !userData.user) return Response.json({ error: "Invalid session" }, { status: 401, headers: cors });

    const admin = createClient(url, service);
    const { data: domain, error: domainError } = await admin.from("commercial_tenant_domains")
      .select("id,tenant_id,hostname,verification_status,verification_token_hash")
      .eq("id", domain_id).maybeSingle();
    if (domainError || !domain || domain.verification_status !== "pending" || !domain.verification_token_hash) {
      return Response.json({ error: "Pending domain challenge not found" }, { status: 404, headers: cors });
    }
    const { data: membership } = await admin.from("commercial_tenant_memberships")
      .select("member_role").eq("tenant_id", domain.tenant_id).eq("user_id", userData.user.id)
      .eq("membership_status", "active").in("member_role", ["tenant_owner", "company_admin"]).maybeSingle();
    if (!membership) return Response.json({ error: "Tenant owner permission required" }, { status: 403, headers: cors });

    const recordName = "_maaref-verification." + domain.hostname;
    const dnsUrl = "https://cloudflare-dns.com/dns-query?name=" + encodeURIComponent(recordName) + "&type=TXT";
    const dnsResponse = await fetch(dnsUrl, { headers: { accept: "application/dns-json" } });
    if (!dnsResponse.ok) return Response.json({ error: "DNS resolver unavailable; try again later" }, { status: 502, headers: cors });
    const dns = await dnsResponse.json();
    const answers: string[] = (dns.Answer || []).filter((a: any) => a.type === 16).map((a: any) => String(a.data || "").replace(/^"|"$/g, "").replace(/" "/g, ""));
    const match = answers.some((value) => {
      const bytes = new TextEncoder().encode(value);
      return crypto.subtle.digest("SHA-256", bytes).then(async (hash) => {
        const hex = [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, "0")).join("");
        return hex === domain.verification_token_hash;
      });
    });
    const verified = await Promise.all(answers.map(async (value) => {
      const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
      const hex = [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, "0")).join("");
      return hex === domain.verification_token_hash;
    }));
    if (!verified.includes(true)) return Response.json({ verified: false, message: "لم يظهر سجل TXT المطلوب بعد. راجع إعداد DNS وانتظر الانتشار ثم أعد المحاولة." }, { status: 200, headers: cors });

    const { error: finalizeError } = await admin.rpc("commercial_tenant_domain_finalize_verified", { p_domain_id: domain_id });
    if (finalizeError) return Response.json({ error: "DNS matched but database finalization failed" }, { status: 500, headers: cors });
    return Response.json({ verified: true, message: "تم إثبات ملكية الدومين بنجاح." }, { headers: cors });
  } catch (_error) {
    return Response.json({ error: "Unexpected verification error" }, { status: 500, headers: cors });
  }
});
