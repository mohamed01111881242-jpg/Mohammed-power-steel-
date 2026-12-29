import { createClient } from "npm:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";
import { deliverPushFanout } from "./delivery-runtime.mjs";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-maaref-dispatch-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}") as Record<string, string>;
const legacyServiceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
// SUPABASE_SECRET_KEYS maps "default" to an environment-variable NAME, not the key value.
const resolvedSecretKeys = Object.values(secretKeys).map((envName) => Deno.env.get(envName) || "").filter(Boolean);
const serviceRoleKey = (secretKeys["default"] ? Deno.env.get(secretKeys["default"]) : "") || legacyServiceRoleKey;
const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), { status, headers: { ...cors, "Content-Type": "application/json" } });

async function sendWhatsApp(phone: string, title: string, body: string, targetPath: string) {
  const token = Deno.env.get("META_WHATSAPP_ACCESS_TOKEN");
  const phoneId = Deno.env.get("META_WHATSAPP_PHONE_NUMBER_ID");
  const template = Deno.env.get("META_WHATSAPP_TEMPLATE_NAME");
  const language = Deno.env.get("META_WHATSAPP_TEMPLATE_LANGUAGE") || "ar";
  const version = Deno.env.get("META_GRAPH_VERSION");
  const baseUrl = Deno.env.get("MAAREF_APP_BASE_URL");
  if (!token || !phoneId || !template || !version || !baseUrl) throw new Error("WhatsApp Cloud API secrets or approved template are not configured");
  const url = new URL(targetPath.replace(/^\/+/, ""), baseUrl.endsWith("/") ? baseUrl : baseUrl + "/").toString();
  const response = await fetch(`https://graph.facebook.com/${version}/${phoneId}/messages`, {
    method: "POST",
    headers: { "Authorization": `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      messaging_product: "whatsapp", recipient_type: "individual", to: phone.replace(/\D/g, ""), type: "template",
      template: { name: template, language: { code: language }, components: [{ type: "body", parameters: [
        { type: "text", text: title.slice(0, 180) }, { type: "text", text: body.slice(0, 180) }, { type: "text", text: url.slice(0, 220) },
      ] }] },
    }),
  });
  if (!response.ok) throw new Error(`WhatsApp API returned HTTP ${response.status}: ${(await response.text()).slice(0, 400)}`);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  let input: Record<string, unknown>;
  try { input = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }

  if (input.action === "get-config") {
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    if (!token) return json({ error: "Authentication required" }, 401);
    const { data, error } = await admin.auth.getUser(token);
    if (error || !data.user) return json({ error: "Invalid session" }, 401);
    const publicKey = Deno.env.get("MAAREF_VAPID_PUBLIC_KEY");
    if (!publicKey || !Deno.env.get("MAAREF_VAPID_PRIVATE_KEY") || !Deno.env.get("MAAREF_VAPID_SUBJECT")) return json({ error: "Push notifications are not fully configured" }, 503);
    return json({ vapid_public_key: publicKey });
  }

  if (input.action !== "dispatch" && input.action !== "auth-check") return json({ error: "Unsupported action" }, 400);
  const expectedSecret = Deno.env.get("MAAREF_DISPATCH_SECRET");
  const suppliedSecret = req.headers.get("x-maaref-dispatch-secret");
  const bearerToken = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const apiKey = req.headers.get("apikey") || "";
  // verify_jwt=true validates the Bearer JWT signature before this handler runs.
  // We then restrict this worker endpoint to this project's service_role claim.
  let bearerClaims: Record<string, unknown> = {};
  try {
    const payloadPart = bearerToken.split(".")[1] || "";
    const normalized = payloadPart.replace(/-/g, "+").replace(/_/g, "/");
    bearerClaims = JSON.parse(atob(normalized.padEnd(Math.ceil(normalized.length / 4) * 4, "=")));
  } catch { bearerClaims = {}; }
  const isServiceRoleCall =
    bearerClaims.role === "service_role" &&
    bearerClaims.iss === "supabase" &&
    bearerClaims.ref === "llkxjglbxxsrhagjfhqx" &&
    Number(bearerClaims.exp || 0) * 1000 > Date.now();
  const isSharedSecretCall = Boolean(expectedSecret && suppliedSecret && suppliedSecret === expectedSecret);
  if (!isServiceRoleCall && !isSharedSecretCall) return json({ error: "Forbidden" }, 403);
  if (input.action === "auth-check") {
    const { count, error } = await admin.from("maaref_notification_jobs").select("id", { count: "exact", head: true });
    if (error) return json({ success: false, authenticated: true, database_access: false, error: error.message }, 500);
    return json({ success: true, authenticated: true, database_access: true, pending_queue_visible: typeof count === "number", mode: isServiceRoleCall ? "service-role" : "shared-secret" });
  }

  const now = new Date().toISOString();
  // Recover jobs whose worker died after claiming them. next_attempt_at doubles as
  // a bounded processing lease while status=processing.
  const { error: exhaustedLeaseError } = await admin.from("maaref_notification_jobs")
    .update({ status: "failed", last_error: "Processing lease expired after maximum attempts" })
    .eq("status", "processing").gte("attempts", 5).lte("next_attempt_at", now);
  if (exhaustedLeaseError) return json({ error: "Could not close exhausted notification jobs" }, 500);
  const { error: recoveryError } = await admin.from("maaref_notification_jobs")
    .update({ status: "pending", next_attempt_at: now, last_error: "Recovered expired processing lease" })
    .eq("status", "processing").lt("attempts", 5).lte("next_attempt_at", now);
  if (recoveryError) return json({ error: "Could not recover expired notification jobs" }, 500);
  const { data: jobs, error: jobsError } = await admin.from("maaref_notification_jobs")
    .select("id,user_id,notification_id,channel,attempts,maaref_notifications(id,title,body,target_path,payload)")
    .eq("status", "pending").lte("next_attempt_at", now).order("created_at", { ascending: true }).limit(80);
  if (jobsError) return json({ error: jobsError.message }, 500);
  let sent = 0, skipped = 0, failed = 0, claimed = 0;

  for (const job of jobs || []) {
    const { data: lock, error: claimError } = await admin.from("maaref_notification_jobs")
      .update({ status: "processing", attempts: Number(job.attempts || 0) + 1, next_attempt_at: new Date(Date.now() + 5 * 60_000).toISOString(), last_error: null })
      .eq("id", job.id).eq("status", "pending").select("id").maybeSingle();
    if (claimError) return json({ error: "Could not claim notification job" }, 500);
    if (!lock) continue;
    claimed++;
    const notification = Array.isArray(job.maaref_notifications) ? job.maaref_notifications[0] : job.maaref_notifications;
    try {
      if (!notification) throw new Error("Notification record missing");
      const { data: prefs, error: prefsError } = await admin.from("maaref_notification_preferences").select("*").eq("user_id", job.user_id).maybeSingle();
      if (prefsError) throw new Error("Could not load notification preferences");
      if (job.channel === "push") {
        if (prefs?.push_enabled === false) {
          const { error: skipError } = await admin.from("maaref_notification_jobs").update({ status: "skipped" }).eq("id", job.id);
          if (skipError) throw new Error("Could not persist skipped notification state"); skipped++; continue;
        }
        const { data: subscriptions, error: subError } = await admin.from("maaref_push_subscriptions").select("id,endpoint,p256dh,auth_secret").eq("user_id", job.user_id);
        if (subError) throw subError;
        if (!subscriptions?.length) {
          const { error: skipError } = await admin.from("maaref_notification_jobs").update({ status: "skipped" }).eq("id", job.id);
          if (skipError) throw new Error("Could not persist skipped notification state"); skipped++; continue;
        }
        const pub = Deno.env.get("MAAREF_VAPID_PUBLIC_KEY"), priv = Deno.env.get("MAAREF_VAPID_PRIVATE_KEY"), subject = Deno.env.get("MAAREF_VAPID_SUBJECT");
        if (!pub || !priv || !subject) throw new Error("VAPID secrets are not configured");
        webpush.setVapidDetails(subject, pub, priv);
        const payload = JSON.stringify({ notification_id: notification.id, title: notification.title, body: notification.body, url: notification.target_path, tag: `maaref-${notification.id}` });
        await deliverPushFanout(subscriptions, payload, {
          send: (sub: { id: string; endpoint: string; p256dh: string; auth_secret: string }, body: string) => webpush.sendNotification(
            { endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth_secret } },
            body,
          ),
          removeExpired: async (sub: { id: string }) => {
            const { error: deleteError } = await admin.from("maaref_push_subscriptions").delete().eq("id", sub.id);
            if (deleteError) throw new Error("Could not remove expired push subscription");
          },
        });
      } else if (job.channel === "whatsapp") {
        if (!prefs?.whatsapp_enabled || !prefs?.whatsapp_phone || !prefs?.whatsapp_consent_at) {
          const { error: skipError } = await admin.from("maaref_notification_jobs").update({ status: "skipped" }).eq("id", job.id);
          if (skipError) throw new Error("Could not persist skipped notification state"); skipped++; continue;
        }
        const waConfigured = Deno.env.get("META_WHATSAPP_ACCESS_TOKEN") && Deno.env.get("META_WHATSAPP_PHONE_NUMBER_ID") && Deno.env.get("META_WHATSAPP_TEMPLATE_NAME") && Deno.env.get("META_GRAPH_VERSION") && Deno.env.get("MAAREF_APP_BASE_URL");
        if (!waConfigured) {
          const { error: deferError } = await admin.from("maaref_notification_jobs").update({ status: "pending", attempts: Number(job.attempts || 0), next_attempt_at: new Date(Date.now() + 60 * 60_000).toISOString(), last_error: "WhatsApp integration is not configured yet" }).eq("id", job.id);
          if (deferError) throw new Error("Could not defer unconfigured WhatsApp job");
          skipped++; continue;
        }
        await sendWhatsApp(prefs.whatsapp_phone, notification.title, notification.body, notification.target_path);
      } else {
        throw new Error("Unsupported notification channel");
      }
      const { error: sentUpdateError } = await admin.from("maaref_notification_jobs").update({ status: "sent", sent_at: new Date().toISOString(), last_error: null }).eq("id", job.id);
      if (sentUpdateError) throw new Error("Could not persist sent notification state"); sent++;
    } catch (error) {
      const message = String((error as Error)?.message || error).slice(0, 700), attempts = Number(job.attempts || 0) + 1, terminal = attempts >= 5;
      const { error: failureUpdateError } = await admin.from("maaref_notification_jobs").update({
        status: terminal ? "failed" : "pending", last_error: message,
        next_attempt_at: new Date(Date.now() + Math.min(60, 2 ** attempts) * 60_000).toISOString(),
      }).eq("id", job.id);
      if (failureUpdateError) return json({ error: "Could not persist notification failure state" }, 500);
      failed++;
    }
  }
  return json({ success: true, scanned: jobs?.length || 0, claimed, sent, skipped, failed });
});