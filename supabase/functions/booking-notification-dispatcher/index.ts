import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const projectRef = "llkxjglbxxsrhagjfhqx";
const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

type OutboxRow = {
  id: string;
  event_id: number;
  reservation_id: string;
  organization_id: string;
  recipient_scope: "customer" | "organization";
  recipient_user_id: string | null;
  template_key: "booking_created" | "booking_confirmed" | "booking_rejected" | "booking_cancelled" | "booking_expired";
  lease_token: string;
};

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

function serviceRoleClaims(token: string): boolean {
  try {
    const part = token.split(".")[1] || "";
    const normalized = part.replace(/-/g, "+").replace(/_/g, "/");
    const claims = JSON.parse(atob(normalized.padEnd(Math.ceil(normalized.length / 4) * 4, "=")));
    return claims.role === "service_role"
      && claims.iss === "supabase"
      && claims.ref === projectRef
      && Number(claims.exp || 0) * 1000 > Date.now();
  } catch {
    return false;
  }
}

function safeCode(error: unknown): string {
  const message = error instanceof Error ? error.message.toLowerCase() : "";
  if (message.includes("membership")) return "organization_membership_lookup_failed";
  if (message.includes("preference")) return "notification_preference_lookup_failed";
  if (message.includes("notification insert")) return "notification_insert_failed";
  if (message.includes("reservation")) return "booking_lookup_failed";
  if (message.includes("no organization recipients")) return "no_organization_recipients";
  return "booking_notification_dispatch_failed";
}

function copyFor(template: OutboxRow["template_key"], scope: OutboxRow["recipient_scope"], when: string) {
  const customer: Record<OutboxRow["template_key"], [string, string]> = {
    booking_created: ["تم استلام طلب الحجز", "طلبك بانتظار تأكيد المنشأة. الموعد المطلوب: " + when],
    booking_confirmed: ["تم تأكيد حجزك", "تم تأكيد موعد حجزك: " + when],
    booking_rejected: ["تعذر تأكيد الحجز", "لم تتم الموافقة على الموعد المطلوب: " + when],
    booking_cancelled: ["تم إلغاء الحجز", "تم إلغاء موعد الحجز: " + when],
    booking_expired: ["انتهت مهلة تأكيد الحجز", "انتهت مهلة انتظار التأكيد للموعد: " + when],
  };
  const organization: Record<OutboxRow["template_key"], [string, string]> = {
    booking_created: ["طلب حجز جديد", "يوجد طلب حجز جديد يحتاج إلى المراجعة. الموعد المطلوب: " + when],
    booking_confirmed: ["تم تأكيد الحجز", "تم تأكيد حجز موعد: " + when],
    booking_rejected: ["تم رفض طلب الحجز", "تم رفض طلب الموعد: " + when],
    booking_cancelled: ["تم إلغاء الحجز", "تم إلغاء موعد الحجز: " + when],
    booking_expired: ["انتهت مهلة طلب الحجز", "انتهت مهلة تأكيد طلب الموعد: " + when],
  };
  return (scope === "customer" ? customer : organization)[template];
}

async function deliverOutboxRow(row: OutboxRow) {
  const { data: booking, error: bookingError } = await admin
    .from("booking_reservations")
    .select("id,customer_id,starts_at,resource_id")
    .eq("id", row.reservation_id)
    .maybeSingle();
  if (bookingError || !booking) throw new Error("reservation lookup failed");

  const { data: resource, error: resourceError } = await admin
    .from("booking_resources")
    .select("id,provider_id,resource_name")
    .eq("id", booking.resource_id)
    .maybeSingle();
  if (resourceError || !resource) throw new Error("reservation resource lookup failed");

  const { data: provider, error: providerError } = await admin
    .from("booking_providers")
    .select("organization_id,timezone")
    .eq("id", resource.provider_id)
    .maybeSingle();
  if (providerError || !provider) throw new Error("reservation provider lookup failed");

  let recipientIds: string[] = [];
  if (row.recipient_scope === "customer") {
    if (!row.recipient_user_id || row.recipient_user_id !== booking.customer_id) {
      throw new Error("reservation customer recipient mismatch");
    }
    recipientIds = [row.recipient_user_id];
  } else {
    if (provider.organization_id !== row.organization_id) {
      throw new Error("reservation organization scope mismatch");
    }
    const { data: members, error: membersError } = await admin
      .from("memberships")
      .select("user_id")
      .eq("organization_id", row.organization_id)
      .in("member_role", ["owner", "admin", "manager", "staff"]);
    if (membersError) throw new Error("organization membership lookup failed");
    recipientIds = [...new Set((members || []).map((member) => member.user_id).filter(Boolean))];
    if (!recipientIds.length) throw new Error("no organization recipients");
  }

  const { data: preferences, error: preferencesError } = await admin
    .from("maaref_notification_preferences")
    .select("user_id,in_app_enabled")
    .in("user_id", recipientIds);
  if (preferencesError) throw new Error("notification preference lookup failed");
  const preferenceMap = new Map((preferences || []).map((item) => [item.user_id, item.in_app_enabled]));
  const enabledRecipients = recipientIds.filter((userId) => preferenceMap.get(userId) !== false);

  if (enabledRecipients.length) {
    let when = booking.starts_at;
    try {
      when = new Date(booking.starts_at).toLocaleString("ar-EG", {
        timeZone: provider.timezone,
        dateStyle: "medium",
        timeStyle: "short",
      });
    } catch {
      // Keep the source ISO timestamp if a locale/timezone formatter is unavailable.
    }
    const [title, body] = copyFor(row.template_key, row.recipient_scope, when);
    const targetPath = row.recipient_scope === "customer" ? "customer.html" : "provider.html";
    const notifications = enabledRecipients.map((userId) => ({
      user_id: userId,
      event_key: "booking:" + row.event_id + ":" + userId,
      category: "system",
      title,
      body,
      target_path: targetPath,
      payload: {
        reservation_id: row.reservation_id,
        resource_id: resource.id,
        organization_id: row.organization_id,
        event_id: row.event_id,
        template_key: row.template_key,
      },
    }));
    const { error: insertError } = await admin
      .from("maaref_notifications")
      .upsert(notifications, {
        onConflict: "user_id,event_key",
        ignoreDuplicates: true,
      });
    if (insertError) throw new Error("notification insert failed");
  }

  const { error: finishError } = await admin.rpc("booking_finish_notification_outbox", {
    p_outbox_id: row.id,
    p_lease_token: row.lease_token,
    p_delivered: true,
    p_error_code: null,
  });
  if (finishError) throw new Error("outbox completion failed");
  return { id: row.id, status: "delivered", recipient_count: enabledRecipients.length };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  if (!supabaseUrl || !serviceRoleKey) return json({ error: "Worker configuration unavailable" }, 503);

  let input: Record<string, unknown>;
  try {
    input = await req.json();
  } catch {
    return json({ error: "Invalid JSON" }, 400);
  }

  const bearer = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  if (!serviceRoleClaims(bearer)) return json({ error: "Forbidden" }, 403);

  if (input.action === "auth-check") {
    const { error } = await admin
      .from("booking_notification_outbox")
      .select("id", { head: true, count: "exact" })
      .limit(1);
    if (error) {
      return json({
        success: false,
        authenticated: true,
        database_ready: false,
        error: "Booking notification schema is not installed or unavailable",
      }, 503);
    }
    return json({
      success: true,
      authenticated: true,
      database_ready: true,
      worker: "booking-notification-dispatcher",
    });
  }
  if (input.action !== "dispatch") return json({ error: "Unsupported action" }, 400);

  // Expire old holds first so their lifecycle events enter the same outbox
  // and can be delivered by this run. The RPC itself is bounded and uses SKIP LOCKED.
  const { data: expiredHolds, error: expiryError } = await admin.rpc("booking_expire_stale_holds", {
    p_limit: 100,
  });
  if (expiryError) return json({ error: "Booking hold cleanup unavailable" }, 503);

  const requested = Number(input.limit || 5);
  const limit = Number.isFinite(requested) ? Math.min(5, Math.max(1, Math.trunc(requested))) : 5;
  const { data: rows, error: claimError } = await admin.rpc("booking_claim_notification_outbox", {
    p_limit: limit,
  });
  if (claimError) return json({ error: "Booking notification queue unavailable" }, 503);

  const results: Array<Record<string, unknown>> = [];
  let delivered = 0;
  let failed = 0;
  for (const row of (rows || []) as OutboxRow[]) {
    try {
      const result = await deliverOutboxRow(row);
      results.push(result);
      delivered++;
    } catch (error) {
      const code = safeCode(error);
      const { error: retryError } = await admin.rpc("booking_finish_notification_outbox", {
        p_outbox_id: row.id,
        p_lease_token: row.lease_token,
        p_delivered: false,
        p_error_code: code,
      });
      results.push({
        id: row.id,
        status: retryError ? "lease_or_retry_update_failed" : "retry_or_dead",
        error_code: code,
      });
      failed++;
    }
  }

  return json({
    success: failed === 0,
    expired_holds: Number(expiredHolds || 0),
    claimed: rows?.length || 0,
    delivered,
    failed,
    results,
  });
});
