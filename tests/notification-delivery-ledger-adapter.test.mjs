import test from "node:test";
import assert from "node:assert/strict";
import { webcrypto } from "node:crypto";
import {
  createNotificationDeliveryLedgerAdapter,
  hashNotificationDestination,
  notificationDeliveryLedgerRpcNames,
} from "../supabase/functions/maaref-notification-dispatcher/delivery-ledger-adapter.mjs";

test("destination hashes are stable, channel-scoped and do not expose raw identities", async () => {
  const pushA = await hashNotificationDestination("push", "https://push.example.test/send?token=secret#fragment", webcrypto);
  const pushB = await hashNotificationDestination("push", "https://push.example.test/send?token=secret", webcrypto);
  const phone = await hashNotificationDestination("whatsapp", "+201001234567", webcrypto);
  assert.equal(pushA, pushB);
  assert.match(pushA, /^[0-9a-f]{64}$/);
  assert.match(phone, /^[0-9a-f]{64}$/);
  assert.notEqual(pushA, phone);
  assert.notEqual(phone, "201001234567");
});

test("enqueue sends only SHA-256 destination digests to the database RPC", async () => {
  const calls = [];
  const admin = {
    rpc: async (name, args) => {
      calls.push({ name, args });
      return { data: [{ id: "ledger-1", destination_hash: args.p_destinations[0].destination_hash }], error: null };
    },
  };
  const adapter = createNotificationDeliveryLedgerAdapter(admin, { cryptoImpl: webcrypto });
  const rows = await adapter.enqueue({
    notificationId: "notification-1",
    channel: "whatsapp",
    destinations: [{ identity: "+201001234567" }],
  });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].name, notificationDeliveryLedgerRpcNames.enqueue);
  assert.equal(calls[0].args.p_notification_id, "notification-1");
  assert.equal(calls[0].args.p_channel, "whatsapp");
  assert.equal(calls[0].args.p_destinations[0].destination_hash.length, 64);
  assert.equal(JSON.stringify(calls[0].args).includes("201001234567"), false);
  assert.equal(rows[0].id, "ledger-1");
});

test("claim and state transitions use only destination ledger RPCs", async () => {
  const calls = [];
  const admin = {
    rpc: async (name, args) => {
      calls.push({ name, args });
      return { data: true, error: null };
    },
  };
  const adapter = createNotificationDeliveryLedgerAdapter(admin, { cryptoImpl: webcrypto });
  assert.equal(await adapter.claim("ledger-2", 4), true);
  assert.equal(await adapter.markSent("ledger-2", "provider-msg-1"), true);
  assert.equal(await adapter.markFailed("ledger-2", { message: "rate limit", retryable: true, maxAttempts: 4 }), true);
  assert.equal(await adapter.markUnknown("ledger-2", { message: "timeout", reason: "ambiguous" }), true);
  assert.deepEqual(calls.map((call) => call.name), [
    notificationDeliveryLedgerRpcNames.claim,
    notificationDeliveryLedgerRpcNames.sent,
    notificationDeliveryLedgerRpcNames.failed,
    notificationDeliveryLedgerRpcNames.unknown,
  ]);
  assert.equal(calls[1].args.p_provider_message_id, "provider-msg-1");
  assert.equal(calls[2].args.p_retryable, true);
  assert.match(calls[3].args.p_reason, /^ambiguous: timeout$/);
});

test("invalid channels, insecure Push endpoints and non-E.164 WhatsApp numbers fail closed", async () => {
  await assert.rejects(hashNotificationDestination("email", "person@example.test", webcrypto), /Unsupported/);
  await assert.rejects(hashNotificationDestination("push", "http://push.example.test/endpoint", webcrypto), /HTTPS/);
  await assert.rejects(hashNotificationDestination("whatsapp", "01001234567", webcrypto), /E.164/);
});

test("database RPC errors are surfaced and never treated as successful state transitions", async () => {
  const adapter = createNotificationDeliveryLedgerAdapter({
    rpc: async () => ({ data: true, error: { message: "synthetic database outage" } }),
  }, { cryptoImpl: webcrypto });
  await assert.rejects(adapter.claim("ledger-3"), /synthetic database outage/);
  await assert.rejects(adapter.markSent("ledger-3"), /synthetic database outage/);
});

test("adapter callback binding preserves destination IDs and delivery receipts", async () => {
  const calls = [];
  const adapter = {
    claim: async (id, maxAttempts) => { calls.push(["claim", id, maxAttempts]); return true; },
    markSent: async (id, messageId) => { calls.push(["sent", id, messageId]); return true; },
    markFailed: async (id, detail) => { calls.push(["failed", id, detail.reason]); return true; },
    markUnknown: async (id, detail) => { calls.push(["unknown", id, detail.reason]); return true; },
  };
  const { bindNotificationDeliveryLedger } = await import("../supabase/functions/maaref-notification-dispatcher/delivery-ledger-adapter.mjs");
  const callbacks = bindNotificationDeliveryLedger(adapter, {
    removeExpired: async (row) => calls.push(["expired", row.id]),
  });
  const row = { id: "delivery-42" };
  assert.equal(await callbacks.claim(row, { maxAttempts: 3 }), true);
  await callbacks.markSent(row, { messageId: "provider-42" });
  await callbacks.markFailed(row, { reason: "provider_rejected" });
  await callbacks.markUnknown(row, { reason: "timeout" });
  await callbacks.removeExpired(row);
  assert.deepEqual(calls, [
    ["claim", "delivery-42", 3],
    ["sent", "delivery-42", "provider-42"],
    ["failed", "delivery-42", "provider_rejected"],
    ["unknown", "delivery-42", "timeout"],
    ["expired", "delivery-42"],
  ]);
});

test("expired sending leases are reconciled to unknown through a bounded RPC", async () => {
  const calls = [];
  const adapter = createNotificationDeliveryLedgerAdapter({
    rpc: async (name, args) => {
      calls.push({ name, args });
      return { data: 7, error: null };
    },
  }, { cryptoImpl: webcrypto });
  assert.equal(await adapter.reconcileExpired(900), 7);
  assert.deepEqual(calls, [{
    name: notificationDeliveryLedgerRpcNames.reconcile,
    args: { p_limit: 500 },
  }]);
});
