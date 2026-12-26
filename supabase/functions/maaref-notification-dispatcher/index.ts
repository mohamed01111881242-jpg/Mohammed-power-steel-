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

function constantTimeEquals(left: string, right: string): boolean {
  if (left.length !== right.length) return false;
  let difference = 0;
  for (let index = 0; index < left.length; index++) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
}

function safeTargetPath(value: unknown): string {
  if (typeof value !== "string" || !value.trim()) throw new Error("Notification target path is invalid");
  const raw = value.trim();
  if (/^[a-z][a-z0-9+.-]*:/i.test(raw) || raw.startsWith("//") || raw.includes("\\") || /[\u0000-\u001f\u007f]/.test(raw)) {
    throw new Error("Notification target path is invalid");
  }
  if (raw.split(/[?#]/, 1)[0].split("/").some((segment) => segment === "." || segment === "..")) {
    throw new Error("Notification target path is invalid");
  }
  const parsed = new URL(raw, "https://maaref.invalid/");
  if (parsed.origin !== "https://maaref.invalid") throw new Error("Notification target path is invalid");
  return `${parsed.pathname}${parsed.search}${parsed.hash}`;
}

function buildWhatsAppTargetUrl(baseUrl: string, targetPath: string): string {
  const base = new URL(baseUrl);
  if (base.protocol !== "https:" || base.username || base.password) throw new Error("App base URL must use HTTPS");
  if (!base.pathname.endsWith("/")) base.pathname += "/";
  const url = new URL(safeTargetPath(targetPath).replace(/^\/+/, ""), base);
  if (url.origin !== base.origin) throw new Error("Notification target URL is invalid");
  return url.toString();
}

async function sendWhatsApp(phone: string, title: string, body: string, targetPath: string) {
  const token = Deno.env.get("META_WHATSAPP_ACCESS_TOKEN");
  const phoneId = Deno.env.get("META_WHATSAPP_PHONE_NUMBER_ID");
  const template = Deno.env.get("META_WHATSAPP_TEMPLATE_NAME");
  const language = Deno.env.get("META_WHATSAPP_TEMPLATE_LANGUAGE") || "ar";
  const version = Deno.env.get("META_GRAPH_VERSION");
  const baseUrl = Deno.env.get("MAAREF_APP_BASE_URL");
  if (!token || !phoneId || !template || !version || !baseUrl) throw new Error("WhatsApp Cloud API secrets or approved template are not configured");
  const url = buildWhatsAppTargetUrl(baseUrl, targetPath);
  const response = await fetch(`https://graph.facebook.com/${version}/${phoneId}/messages`, {
    method: "POST",
    headers: { "Authorization": `Bearer ${token}`, "Content-Type": "application/json" },
    signal: AbortSignal.timeout(12000),
    body: JSON.stringify({
      messaging_product: "whatsapp", recipient_type: "individual", to: phone.replace(/\D/g, ""), type: "template",
      template: { name: template, language: { code: language }, components: [{ type: "body", parameters: [
        { type: "text", text: title.slice(0, 180) }, { type: "text", text: body.slice(0, 180) }, { type: "text", text: url.slice(0, 220) },
      ] }] },
    }),
  });
  if (!response.ok) throw new Error(`WhatsApp API returned HTTP ${response.status}`);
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
  const isServiceRoleCall = bearerToken.length > 0 && constantTimeEquals(bearerToken, serviceRoleKey);
  const isSharedSecretCall = Boolean(expectedSecret && suppliedSecret && constantTimeEquals(suppliedSecret, expectedSecret));
  if (!isServiceRoleCall && !isSharedSecretCall) return json({ error: "Forbidden" }, 403);

  const now = new Date().toISOString();
  const { data: jobs, error: jobsError } = await admin.from("maaref_notification_jobs")
    .select("id,user_id,notification_id,channel,attempts,maaref_notifications(id,title,body,target_path,payload)")
    .or(`status.eq.pending,and(status.eq.processing,lease_expires_at.lt.${now}),and(status.eq.processing,lease_expires_at.is.null)`)
    .lte("next_attempt_at", now).order("created_at", { ascending: true }).limit(80);
  if (jobsError) return json({ error: jobsError.message }, 500);
  let sent = 0, skipped = 0, failed = 0, claimed = 0;

  for (const job of jobs || []) {
    const leaseUntil = new Date(Date.now() + 10 * 60_000).toISOString();
    const { data: lock } = await admin.from("maaref_notification_jobs")
      .update({ status: "processing", claimed_at: now, lease_expires_at: leaseUntil, attempts: Number(job.attempts || 0) + 1, last_error: null })
      .eq("id", job.id)
      .or(`status.eq.pending,and(status.eq.processing,lease_expires_at.lt.${now})`)
      .lte("next_attempt_at", now).select("id").maybeSingle();
    if (!lock) continue;
    claimed++;
    const notification = Array.isArray(job.maaref_notifications) ? job.maaref_notifications[0] : job.maaref_notifications;
    try {
      if (!notification) throw new Error("Notification record missing");
      const { data: prefs } = await admin.from("maaref_notification_preferences").select("*").eq("user_id", job.user_id).maybeSingle();
      if (job.channel === "push") {
        if (prefs?.push_enabled === false) {
          await admin.from("maaref_notification_jobs").update({ status: "skipped", lease_expires_at: null }).eq("id", job.id); skipped++; continue;
        }
        const { data: subscriptions, error: subError } = await admin.from("maaref_push_subscriptions").select("id,endpoint,p256dh,auth_secret").eq("user_id", job.user_id);
        if (subError) throw subError;
        if (!subscriptions?.length) {
          await admin.from("maaref_notification_jobs").update({ status: "skipped", claimed_at: null, lease_expires_at: null }).eq("id", job.id); skipped++; continue;
        }
        const pub = Deno.env.get("MAAREF_VAPID_PUBLIC_KEY"), priv = Deno.env.get("MAAREF_VAPID_PRIVATE_KEY"), subject = Deno.env.get("MAAREF_VAPID_SUBJECT");
        if (!pub || !priv || !subject) throw new Error("VAPID secrets are not configured");
        webpush.setVapidDetails(subject, pub, priv);
        const payload = JSON.stringify({ notification_id: notification.id, title: notification.title, body: notification.body, url: safeTargetPath(notification.target_path), tag: `maaref-${notification.id}` });
        for (const sub of subscriptions) {
          const { data: priorDelivery, error: deliveryReadError } = await admin.from("maaref_notification_push_deliveries")
            .select("status").eq("job_id", job.id).eq("subscription_id", sub.id).maybeSingle();
          if (deliveryReadError) throw deliveryReadError;
          if (priorDelivery?.status === "sent") continue;

          const { error: deliveryInitError } = await admin.from("maaref_notification_push_deliveries")
            .upsert({ job_id: job.id, subscription_id: sub.id, status: "pending", updated_at: new Date().toISOString() }, { onConflict: "job_id,subscription_id", ignoreDuplicates: true });
          if (deliveryInitError) throw deliveryInitError;
          try {
            await webpush.sendNotification({ endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth_secret } }, payload);
            const { error: deliverySaveError } = await admin.from("maaref_notification_push_deliveries")
              .update({ status: "sent", sent_at: new Date().toISOString(), last_error: null, updated_at: new Date().toISOString() })
              .eq("job_id", job.id).eq("subscription_id", sub.id);
            if (deliverySaveError) throw deliverySaveError;
          } catch (error) {
            const statusCode = Number((error as { statusCode?: number }).statusCode || 0);
            if (statusCode === 404 || statusCode === 410) {
              await admin.from("maaref_notification_push_deliveries")
                .update({ status: "skipped", last_error: "Push subscription expired", updated_at: new Date().toISOString() })
                .eq("job_id", job.id).eq("subscription_id", sub.id);
              await admin.from("maaref_push_subscriptions").delete().eq("id", sub.id);
            } else {
              await admin.from("maaref_notification_push_deliveries")
                .update({ status: "failed", last_error: "Push provider delivery failed", updated_at: new Date().toISOString() })
                .eq("job_id", job.id).eq("subscription_id", sub.id);
              throw error;
            }
          }
        }
      } else if (job.channel === "whatsapp") {
        if (!prefs?.whatsapp_enabled || !prefs?.whatsapp_phone || !prefs?.whatsapp_consent_at) {
          await admin.from("maaref_notification_jobs").update({ status: "skipped", claimed_at: null, lease_expires_at: null }).eq("id", job.id); skipped++; continue;
        }
        const waConfigured = Deno.env.get("META_WHATSAPP_ACCESS_TOKEN") && Deno.env.get("META_WHATSAPP_PHONE_NUMBER_ID") && Deno.env.get("META_WHATSAPP_TEMPLATE_NAME") && Deno.env.get("META_GRAPH_VERSION") && Deno.env.get("MAAREF_APP_BASE_URL");
        if (!waConfigured) {
          await admin.from("maaref_notification_jobs").update({ status: "pending", claimed_at: null, lease_expires_at: null, attempts: Number(job.attempts || 0), next_attempt_at: new Date(Date.now() + 60 * 60_000).toISOString(), last_error: "WhatsApp integration is not configured yet" }).eq("id", job.id);
          skipped++; continue;
        }
        await sendWhatsApp(prefs.whatsapp_phone, notification.title, notification.body, notification.target_path);
      }
      await admin.from("maaref_notification_jobs").update({ status: "sent", sent_at: new Date().toISOString(), claimed_at: null, lease_expires_at: null, last_error: null }).eq("id", job.id); sent++;
    } catch (error) {
      const statusCode = Number((error as { statusCode?: number })?.statusCode || 0);
      const message = error instanceof Error && /^WhatsApp API returned HTTP \d+$/.test(error.message)
        ? error.message
        : statusCode > 0 ? `Push provider returned HTTP ${statusCode}` : "Notification delivery failed; provider details were omitted.";
      const attempts = Number(job.attempts || 0) + 1, terminal = attempts >= 5;
      await admin.from("maaref_notification_jobs").update({
        status: terminal ? "failed" : "pending", claimed_at: null, lease_expires_at: null, last_error: message,
        next_attempt_at: new Date(Date.now() + Math.min(60, 2 ** attempts) * 60_000).toISOString(),
      }).eq("id", job.id); failed++;
    }
  }
  return json({ success: true, scanned: jobs?.length || 0, claimed, sent, skipped, failed });
});