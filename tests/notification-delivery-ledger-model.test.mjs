import test from "node:test";
import assert from "node:assert/strict";

// Test-only reference model. It is deliberately not imported by the Edge Function.
// It documents the delivery-ledger contract before any production schema is proposed.
function key(notificationId, channel, destinationHash) {
  return [notificationId, channel, destinationHash].join(":");
}
function claim(row, now, leaseMs = 300_000) {
  if (row.status !== "pending" || row.nextAttemptAt > now) return false;
  row.status = "sending";
  row.leaseUntil = now + leaseMs;
  row.attempts += 1;
  return true;
}
function complete(row, providerMessageId, now) {
  if (row.status !== "sending") return false;
  row.status = "sent";
  row.providerMessageId = providerMessageId;
  row.sentAt = now;
  row.leaseUntil = null;
  return true;
}
function fail(row, error, now, maxAttempts = 5) {
  if (row.status !== "sending") return false;
  row.lastError = error;
  row.leaseUntil = null;
  if (row.attempts >= maxAttempts) row.status = "failed";
  else {
    row.status = "pending";
    row.nextAttemptAt = now + Math.min(60, 2 ** row.attempts) * 60_000;
  }
  return true;
}
function recoverExpired(row, now) {
  if (row.status !== "sending" || row.leaseUntil > now) return false;
  // A timed-out external request has an unknown outcome. Never auto-send it again.
  row.status = "unknown";
  row.lastError = "Lease expired; provider outcome requires reconciliation";
  row.leaseUntil = null;
  return true;
}
const fresh = (overrides = {}) => ({
  notificationId: "n-1", channel: "push", destinationHash: "sha256:abc",
  status: "pending", attempts: 0, nextAttemptAt: 0, leaseUntil: null,
  providerMessageId: null, sentAt: null, lastError: null, ...overrides,
});

test("idempotency key is stable for the same notification, channel and destination", () => {
  assert.equal(key("n1", "push", "h1"), key("n1", "push", "h1"));
});
test("different device destinations receive different idempotency keys", () => {
  assert.notEqual(key("n1", "push", "device-a"), key("n1", "push", "device-b"));
});
test("different channels cannot collide", () => {
  assert.notEqual(key("n1", "push", "same"), key("n1", "whatsapp", "same"));
});
test("a pending destination can be claimed exactly once by competing workers", () => {
  const row = fresh();
  assert.equal(claim(row, 10), true);
  assert.equal(claim(row, 10), false);
  assert.equal(row.attempts, 1);
});
test("a future retry cannot be claimed early", () => {
  const row = fresh({ nextAttemptAt: 1000 });
  assert.equal(claim(row, 999), false);
  assert.equal(claim(row, 1000), true);
});
test("claim establishes a bounded processing lease", () => {
  const row = fresh();
  claim(row, 100);
  assert.equal(row.leaseUntil, 300100);
});
test("successful provider acknowledgement permanently suppresses another claim", () => {
  const row = fresh();
  claim(row, 1);
  assert.equal(complete(row, "provider-42", 2), true);
  assert.equal(claim(row, 3), false);
  assert.equal(row.status, "sent");
});
test("completion is rejected unless a row is currently sending", () => {
  assert.equal(complete(fresh(), "provider-1", 5), false);
});
test("transient failures retry with exponential backoff", () => {
  const row = fresh();
  claim(row, 100);
  fail(row, "temporary", 200);
  assert.equal(row.status, "pending");
  assert.equal(row.nextAttemptAt, 120200);
});
test("the fifth failed attempt becomes terminal", () => {
  const row = fresh({ attempts: 4 });
  claim(row, 100);
  fail(row, "last failure", 200);
  assert.equal(row.status, "failed");
});
test("an expired sending lease becomes unknown, not an automatic resend", () => {
  const row = fresh();
  claim(row, 100, 50);
  assert.equal(recoverExpired(row, 151), true);
  assert.equal(row.status, "unknown");
  assert.equal(claim(row, 1000), false);
});
test("a live sending lease is not recovered", () => {
  const row = fresh();
  claim(row, 100, 500);
  assert.equal(recoverExpired(row, 599), false);
  assert.equal(row.status, "sending");
});
test("a lease for a non-sending row is ignored", () => {
  assert.equal(recoverExpired(fresh({ status: "sent", leaseUntil: 0 }), 10), false);
});
test("duplicate completion cannot overwrite a completed delivery", () => {
  const row = fresh();
  claim(row, 1);
  assert.equal(complete(row, "p-1", 2), true);
  assert.equal(complete(row, "p-2", 3), false);
  assert.equal(row.providerMessageId, "p-1");
});
