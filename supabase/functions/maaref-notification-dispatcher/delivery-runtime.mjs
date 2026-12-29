// Provider boundary for Push fan-out. Kept dependency-injected so CI can use a fake provider.
// This deliberately does not claim exactly-once delivery; per-destination persistence is a separate ledger.
export async function deliverPushFanout(subscriptions, payload, { send, removeExpired }) {
  let accepted = 0;
  let expired = 0;

  for (const subscription of subscriptions) {
    try {
      await send(subscription, payload);
      accepted += 1;
    } catch (error) {
      const statusCode = Number(error?.statusCode || 0);
      if (statusCode === 404 || statusCode === 410) {
        await removeExpired(subscription);
        expired += 1;
        continue;
      }

      // Preserve the partial outcome for logs/tests; do not silently pretend zero sends occurred.
      const failure = new Error(String(error?.message || error || "Push provider failed"));
      failure.cause = error;
      failure.statusCode = statusCode;
      // A concrete 4xx response (other than timeout/conflict/early-data) is a
      // definite rejection. Socket errors and 5xx responses remain ambiguous.
      failure.definitelyRejected =
        statusCode >= 400 && statusCode < 500 &&
        ![408, 409, 425].includes(statusCode);
      failure.acceptedBeforeFailure = accepted;
      failure.expiredBeforeFailure = expired;
      throw failure;
    }
  }

  return { accepted, expired };
}

export async function sendWhatsAppTemplate({
  phone, title, body, targetPath, token, phoneId, template,
  language = "ar", version, baseUrl, fetchImpl = fetch,
}) {
  if (!token || !phoneId || !template || !version || !baseUrl) {
    throw new Error("WhatsApp Cloud API secrets or approved template are not configured");
  }
  const url = new URL(
    String(targetPath || "").replace(/^\\/+/, ""),
    baseUrl.endsWith("/") ? baseUrl : baseUrl + "/",
  ).toString();
  const response = await fetchImpl(`https://graph.facebook.com/${version}/${phoneId}/messages`, {
    method: "POST",
    headers: { "Authorization": `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      messaging_product: "whatsapp",
      recipient_type: "individual",
      to: String(phone || "").replace(/\\D/g, ""),
      type: "template",
      template: {
        name: template,
        language: { code: language },
        components: [{ type: "body", parameters: [
          { type: "text", text: String(title || "").slice(0, 180) },
          { type: "text", text: String(body || "").slice(0, 180) },
          { type: "text", text: url.slice(0, 220) },
        ] }],
      },
    }),
  });
  const responseBody = await response.text();
  if (!response.ok) {
    const error = new Error(`WhatsApp API returned HTTP ${response.status}: ${responseBody.slice(0, 400)}`);
    error.statusCode = response.status;
    error.definitelyRejected =
      response.status >= 400 && response.status < 500 &&
      ![408, 409, 425].includes(response.status);
    throw error;
  }

  // WhatsApp returns a provider message ID in messages[0].id. Keep successful
  // acceptance even if a proxy/provider omits or malforms the optional JSON body.
  let messageId = null;
  try {
    const parsed = JSON.parse(responseBody);
    const candidate = parsed?.messages?.[0]?.id;
    if (typeof candidate === "string" && candidate.trim()) messageId = candidate.trim();
  } catch {
    // A successful HTTP response remains accepted; reconciliation can use status/time.
  }
  return { accepted: true, status: response.status, messageId };
}
