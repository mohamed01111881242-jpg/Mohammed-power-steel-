// Supabase RPC adapter for the destination-scoped notification ledger.
// RPC names/arguments are a contract for the migration that must be added and
// replay-tested before this adapter is connected to the live dispatcher.
const RPC = Object.freeze({
  enqueue: "maaref_notification_delivery_enqueue",
  claim: "maaref_notification_delivery_claim",
  sent: "maaref_notification_delivery_mark_sent",
  failed: "maaref_notification_delivery_mark_failed",
  unknown: "maaref_notification_delivery_mark_unknown",
  reconcile: "maaref_notification_delivery_reconcile_expired",
});

function assertChannel(channel) {
  if (channel !== "push" && channel !== "whatsapp") {
    throw new Error("Unsupported notification delivery channel");
  }
}

function canonicalIdentity(channel, identity) {
  const value = String(identity || "").trim();
  if (!value) throw new Error("Notification destination identity is required");

  if (channel === "push") {
    const endpoint = new URL(value);
    if (endpoint.protocol !== "https:" || endpoint.username || endpoint.password) {
      throw new Error("Push destination must be a credential-free HTTPS endpoint");
    }
    endpoint.hash = "";
    return endpoint.toString();
  }

  const digits = value.replace(/[^0-9]/g, "");
  if (digits.length < 8 || digits.length > 15 || digits.startsWith("0")) {
    throw new Error("WhatsApp destination must be an E.164 phone number");
  }
  return digits;
}

export async function hashNotificationDestination(channel, identity, cryptoImpl = globalThis.crypto) {
  assertChannel(channel);
  if (!cryptoImpl?.subtle) throw new Error("Web Crypto is required to hash notification destinations");
  const canonical = canonicalIdentity(channel, identity);
  const bytes = new TextEncoder().encode(canonical);
  const digest = await cryptoImpl.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function rpc(admin, name, args) {
  const { data, error } = await admin.rpc(name, args);
  if (error) throw new Error(`Notification ledger RPC ${name} failed: ${error.message || "unknown database error"}`);
  return data;
}

export function createNotificationDeliveryLedgerAdapter(admin, { cryptoImpl = globalThis.crypto } = {}) {
  if (!admin || typeof admin.rpc !== "function") throw new Error("A Supabase service-role client is required");

  return {
    async enqueue({ notificationId, channel, destinations }) {
      assertChannel(channel);
      if (!notificationId) throw new Error("Notification ID is required");
      if (!Array.isArray(destinations) || destinations.length === 0) return [];
      const hashed = await Promise.all(destinations.map(async (destination) => ({
        destination_hash: await hashNotificationDestination(channel, destination.identity, cryptoImpl),
      })));
      const rows = await rpc(admin, RPC.enqueue, {
        p_notification_id: notificationId,
        p_channel: channel,
        p_destinations: hashed,
      });
      if (!Array.isArray(rows)) throw new Error("Notification ledger enqueue returned an invalid result");
      return rows;
    },

    async claim(deliveryId, maxAttempts = 5) {
      if (!deliveryId) throw new Error("Delivery ledger row ID is required");
      const result = await rpc(admin, RPC.claim, {
        p_delivery_id: deliveryId,
        p_max_attempts: maxAttempts,
      });
      return result === true || (Array.isArray(result) && result.length > 0);
    },

    async markSent(deliveryId, providerMessageId = null) {
      const result = await rpc(admin, RPC.sent, {
        p_delivery_id: deliveryId,
        p_provider_message_id: providerMessageId,
      });
      if (result !== true) throw new Error("Notification ledger did not acknowledge sent state");
      return true;
    },

    async markFailed(deliveryId, { message, retryable, maxAttempts = 5 }) {
      const result = await rpc(admin, RPC.failed, {
        p_delivery_id: deliveryId,
        p_error: String(message || "Provider rejected notification").slice(0, 700),
        p_retryable: retryable === true,
        p_max_attempts: maxAttempts,
      });
      if (result !== true) throw new Error("Notification ledger did not acknowledge failed state");
      return true;
    },

    async markUnknown(deliveryId, { message, reason }) {
      const result = await rpc(admin, RPC.unknown, {
        p_delivery_id: deliveryId,
        p_reason: `${reason || "ambiguous_provider_outcome"}: ${String(message || "Unknown provider outcome")}`.slice(0, 700),
      });
      if (result !== true) throw new Error("Notification ledger did not acknowledge unknown state");
      return true;
    },

    async reconcileExpired(limit = 100) {
      const result = await rpc(admin, RPC.reconcile, { p_limit: Math.max(1, Math.min(500, Number(limit) || 100)) });
      const count = Number(result);
      if (!Number.isInteger(count) || count < 0) throw new Error("Notification ledger reconciliation returned an invalid count");
      return count;
    },
  };
}

export const notificationDeliveryLedgerRpcNames = RPC;

export function bindNotificationDeliveryLedger(adapter, { removeExpired = async () => {} } = {}) {
  if (!adapter) throw new Error("Notification ledger adapter is required");
  return {
    claim: (destination, options = {}) => adapter.claim(destination.id, options.maxAttempts ?? 5),
    markSent: (destination, receipt) => adapter.markSent(destination.id, receipt?.messageId ?? null),
    markFailed: (destination, detail) => adapter.markFailed(destination.id, detail),
    markUnknown: (destination, detail) => adapter.markUnknown(destination.id, detail),
    removeExpired: (destination) => removeExpired(destination),
  };
}
