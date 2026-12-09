import { createClient } from "npm:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-maaref-dispatch-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), { status, headers: { ...cors, "Content-Type": "application/json" } });

function resolveNotificationUrl(targetPath: string, configuredBaseUrl: string): string {
  const base = new URL(configuredBaseUrl);
  if (base.protocol !== "https:" || base.username || base.password) {
    throw new Error("Notification app base URL must be a valid HTTPS URL");
  }
  if (/^[a-z][a-z0-9+.-]*:/i.test(targetPath) || targetPath.startsWith("\\") || targetPath.startsWith("//") || targetPath.includes("\\")) {
    throw new Error("Notification target must be a relative in-app path");
  }
  const resolved = new URL(targetPath.replace(/^\/+/, ""), base.toString().endsWith("/") ? base : new URL(base.toString() + "/"));
  if (resolved.origin !== base.origin || resolved.protocol !== "https:" || resolved.username || resolved.password) {
    throw new Error("Notification target must stay on the configured app origin");
  }
  return resolved.toString();
}

async function sendWhatsApp(phone: string, title: string, body: string, targetPath: string) {
  const token = Deno.env.get("META_WHATSAPP_ACCESS_TOKEN");
  const phoneId = Deno.env.get("META_WHATSAPP_PHONE_NUMBER_ID");
  const template = Deno.env.get("META_WHATSAPP_TEMPLATE_NAME");
  const language = Deno.env.get("META_WHATSAPP_TEMPLATE_LANGUAGE") || "ar";
  const version = Deno.env.get("META_GRAPH_VERSION");
  const baseUrl = Deno.env.get("MAAREF_APP_BASE_URL");
  if (!token || !phoneId || !template || !version || !baseUrl) throw new Error("WhatsApp Cloud API secrets or approved template are not configured");
  const url = resolveNotificationUrl(targetPath, baseUrl);
  const normalizedPhone = phone.replace(/\D/g, "");
  if (!normalizedPhone) throw new Error("WhatsApp recipient phone number is invalid");
  const response = await fetch(`https://graph.facebook.com/${version}/${phoneId}/messages`, {
    method: "POST",
    headers: { "Authorization": `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      messaging_product: "whatsapp", recipient_type: "individual", to: normalizedPhone, type: "template",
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

  if (input.action !== "dispatch") return json({ error: "Unsupported action" }, 400);
  const expectedSecret = Deno.env.get("MAAREF_DISPATCH_SECRET");
  const suppliedSecret = req.headers.get("x-maaref-dispatch-secret");
  const bearerToken = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const isServiceRoleCall = bearerToken.length > 0 && bearerToken === serviceRoleKey;
  const isSharedSecretCall = Boolean(expectedSecret && suppliedSecret && suppliedSecret === expectedSecret);
  if (!isServiceRoleCall && !isSharedSecretCall) return json({ error: "Forbidden" }, 403);

  const now = new Date().toISOString();
  // The production jobs table has no claimed_at column. Use next_attempt_at as a
  // 15-minute lease while status=processing, so claims and recovery match the live schema.
  const { error: recoveryError } = await admin.from("maaref_notification_jobs")
    .update({
      status: "pending",
      next_attempt_at: now,
      last_error: "Recovered after an expired notification dispatch lease",
    })
    .eq("status", "processing")
    .lt("next_attempt_at", now);
  if (recoveryError) return json({ error: "Could not recover expired notification jobs", detail: recoveryError.message }, 500);

  const { data: jobs, error: jobsError } = await admin.from("maaref_notification_jobs")
    .select("id,user_id,notification_id,channel,attempts,maaref_notifications(id,title,body,target_path,payload)")
    .eq("status", "pending").lte("next_attempt_at", now).order("created_at", { ascending: true }).limit(80);
  if (jobsError) return json({ error: jobsError.message }, 500);
  let sent = 0, skipped = 0, failed = 0, claimed = 0;

  for (const job of jobs || []) {
    const { data: lock } = await admin.from("maaref_notification_jobs")
      .update({ status: "processing", next_attempt_at: new Date(Date.now() + 15 * 60_000).toISOString(), attempts: Number(job.attempts || 0) + 1, last_error: null })
      .eq("id", job.id).eq("status", "pending").select("id").maybeSingle();
    if (!lock) continue;
    claimed++;
    const notification = Array.isArray(job.maaref_notifications) ? job.maaref_notifications[0] : job.maaref_notifications;
    try {
      if (!notification) throw new Error("Notification record missing");
      const { data: prefs } = await admin.from("maaref_notification_preferences").select("*").eq("user_id", job.user_id).maybeSingle();
      if (job.channel === "push") {
        if (prefs?.push_enabled === false) {
          await admin.from("maaref_notification_jobs").update({ status: "skipped" }).eq("id", job.id); skipped++; continue;
        }
        const { data: subscriptions, error: subError } = await admin.from("maaref_push_subscriptions").select("id,endpoint,p256dh,auth_secret").eq("user_id", job.user_id);
        if (subError) throw subError;
        if (!subscriptions?.length) {
          await admin.from("maaref_notification_jobs").update({ status: "skipped" }).eq("id", job.id); skipped++; continue;
        }
        const pub = Deno.env.get("MAAREF_VAPID_PUBLIC_KEY"), priv = Deno.env.get("MAAREF_VAPID_PRIVATE_KEY"), subject = Deno.env.get("MAAREF_VAPID_SUBJECT");
        if (!pub || !priv || !subject) throw new Error("VAPID secrets are not configured");
        webpush.setVapidDetails(subject, pub, priv);
        const payload = JSON.stringify({ notification_id: notification.id, title: notification.title, body: notification.body, url: notification.target_path, tag: `maaref-${notification.id}` });
        for (const sub of subscriptions) {
          try { await webpush.sendNotification({ endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth_secret } }, payload); }
          catch (error) {
            const statusCode = Number((error as { statusCode?: number }).statusCode || 0);
            if (statusCode === 404 || statusCode === 410) await admin.from("maaref_push_subscriptions").delete().eq("id", sub.id);
            else throw error;
          }
        }
      } else if (job.channel === "whatsapp") {
        if (!prefs?.whatsapp_enabled || !prefs?.whatsapp_phone || !prefs?.whatsapp_consent_at) {
          await admin.from("maaref_notification_jobs").update({ status: "skipped" }).eq("id", job.id); skipped++; continue;
        }
        const waConfigured = Deno.env.get("META_WHATSAPP_ACCESS_TOKEN") && Deno.env.get("META_WHATSAPP_PHONE_NUMBER_ID") && Deno.env.get("META_WHATSAPP_TEMPLATE_NAME") && Deno.env.get("META_GRAPH_VERSION") && Deno.env.get("MAAREF_APP_BASE_URL");
        if (!waConfigured) {
          await admin.from("maaref_notification_jobs").update({ status: "pending", attempts: Number(job.attempts || 0), next_attempt_at: new Date(Date.now() + 60 * 60_000).toISOString(), last_error: "WhatsApp integration is not configured yet" }).eq("id", job.id);
          skipped++; continue;
        }
        await sendWhatsApp(prefs.whatsapp_phone, notification.title, notification.body, notification.target_path);
      }
      await admin.from("maaref_notification_jobs").update({ status: "sent", sent_at: new Date().toISOString(), last_error: null }).eq("id", job.id); sent++;
    } catch (error) {
      const message = String((error as Error)?.message || error).slice(0, 700), attempts = Number(job.attempts || 0) + 1, terminal = attempts >= 5;
      await admin.from("maaref_notification_jobs").update({
        status: terminal ? "failed" : "pending", last_error: message,
        next_attempt_at: new Date(Date.now() + Math.min(60, 2 ** attempts) * 60_000).toISOString(),
      }).eq("id", job.id); failed++;
    }
  }
  return json({ success: true, scanned: jobs?.length || 0, claimed, sent, skipped, failed });
});