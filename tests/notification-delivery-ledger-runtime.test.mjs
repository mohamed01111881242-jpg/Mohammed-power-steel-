import test from "node:test";
import assert from "node:assert/strict";
import { dispatchLedgerDestinations } from "../supabase/functions/maaref-notification-dispatcher/delivery-ledger-runtime.mjs";

const destination = (id) => ({ id });

test("provider acceptance followed by DB acknowledgement failure is quarantined as unknown", async () => {
  const calls = [];
  const result = await dispatchLedgerDestinations([destination("a")], {
    claim: async () => true,
    send: async () => { calls.push("provider-accepted"); return { messageId: "fake-1" }; },
    markSent: async () => { calls.push("db-ack-failed"); throw new Error("synthetic DB outage"); },
    markUnknown: async (row, detail) => { calls.push(["unknown", row.id, detail.providerAccepted, detail.reason]); },
    markFailed: async () => assert.fail("must not schedule an automatic retry"),
  });
  assert.deepEqual(result, { claimed: 1, sent: 0, failed: 0, unknown: 1, expired: 0, skipped: 0, ledgerErrors: 0 });
  assert.deepEqual(calls, ["provider-accepted", "db-ack-failed", ["unknown", "a", true, "acknowledgement_persistence_failed"]]);
});

test("ambiguous provider timeout becomes unknown and is not marked retryable", async () => {
  let unknown = 0;
  const result = await dispatchLedgerDestinations([destination("timeout")], {
    claim: async () => true,
    send: async () => { throw new Error("socket timed out"); },
    markSent: async () => assert.fail("no acknowledgement"),
    markFailed: async () => assert.fail("ambiguous timeout must not be retried automatically"),
    markUnknown: async () => { unknown += 1; },
  });
  assert.equal(result.unknown, 1);
  assert.equal(unknown, 1);
  assert.equal(result.ledgerErrors, 0);
});

test("definite provider rejection is recorded as bounded retryable failure", async () => {
  let failure;
  const result = await dispatchLedgerDestinations([destination("rejected")], {
    claim: async () => true,
    send: async () => { throw Object.assign(new Error("rate limited"), { definitelyRejected: true, statusCode: 429 }); },
    markSent: async () => assert.fail("provider rejected"),
    markFailed: async (row, detail) => { failure = { id: row.id, ...detail }; },
    markUnknown: async () => assert.fail("definite rejection is not ambiguous"),
    maxAttempts: 5,
  });
  assert.equal(result.failed, 1);
  assert.equal(result.ledgerErrors, 0);
  assert.deepEqual(failure, {
    id: "rejected", message: "rate limited", retryable: true, terminal: false,
    reason: "provider_rejected", maxAttempts: 5,
  });
});

test("expired Push destination is cleaned up and marked terminal", async () => {
  const calls = [];
  const result = await dispatchLedgerDestinations([destination("gone")], {
    claim: async () => true,
    send: async () => { throw Object.assign(new Error("gone"), { statusCode: 410 }); },
    markSent: async () => assert.fail("expired destination"),
    markFailed: async (row, detail) => calls.push(["failed", row.id, detail.terminal, detail.reason]),
    markUnknown: async () => assert.fail("expired destination is definite"),
    removeExpired: async (row) => calls.push(["remove", row.id]),
  });
  assert.equal(result.expired, 1);
  assert.equal(result.ledgerErrors, 0);
  assert.deepEqual(calls, [["remove", "gone"], ["failed", "gone", true, "destination_expired"]]);
});

test("partial fan-out preserves acknowledged destination and only retries the failed destination", async () => {
  const state = new Map([["a", "pending"], ["b", "pending"]]);
  const sends = [];
  const run = () => dispatchLedgerDestinations([destination("a"), destination("b")], {
    claim: async (row) => {
      if (state.get(row.id) !== "pending") return false;
      state.set(row.id, "sending");
      return true;
    },
    send: async (row) => {
      sends.push(row.id);
      if (row.id === "b" && sends.filter((id) => id === "b").length === 1) {
        throw Object.assign(new Error("synthetic provider rejection"), { definitelyRejected: true });
      }
      return { messageId: "fake-" + row.id };
    },
    markSent: async (row) => state.set(row.id, "sent"),
    markFailed: async (row, detail) => state.set(row.id, detail.retryable ? "pending" : "failed"),
    markUnknown: async (row) => state.set(row.id, "unknown"),
  });

  const first = await run();
  assert.equal(first.sent, 1);
  assert.equal(first.failed, 1);
  assert.deepEqual([...state.entries()], [["a", "sent"], ["b", "pending"]]);
  const second = await run();
  assert.equal(second.sent, 1);
  assert.equal(second.skipped, 1);
  assert.deepEqual(sends, ["a", "b", "b"]);
  assert.deepEqual([...state.entries()], [["a", "sent"], ["b", "sent"]]);
});


test("ledger adapter failure on one destination does not block independent destinations", async () => {
  const sent = [];
  const result = await dispatchLedgerDestinations([destination("broken"), destination("healthy")], {
    claim: async (row) => {
      if (row.id === "broken") throw new Error("synthetic ledger read failure");
      return true;
    },
    send: async (row) => { sent.push(row.id); return { messageId: "fake-" + row.id }; },
    markSent: async () => {},
    markFailed: async () => {},
    markUnknown: async () => {},
  });
  assert.deepEqual(sent, ["healthy"]);
  assert.equal(result.ledgerErrors, 1);
  assert.equal(result.sent, 1);
  assert.equal(result.skipped, 0);
});

test("failed unknown-state persistence after provider acceptance is counted without resending", async () => {
  const sends = [];
  const result = await dispatchLedgerDestinations([destination("a"), destination("b")], {
    claim: async () => true,
    send: async (row) => { sends.push(row.id); return { messageId: "fake-" + row.id }; },
    markSent: async (row) => { if (row.id === "a") throw new Error("ack outage"); },
    markUnknown: async (row) => { if (row.id === "a") throw new Error("unknown-state write outage"); },
    markFailed: async () => {},
  });
  assert.deepEqual(sends, ["a", "b"]);
  assert.equal(result.ledgerErrors, 1);
  assert.equal(result.sent, 1);
  assert.equal(result.unknown, 0);
});


test("failed state persistence for a rejected destination does not block later destinations", async () => {
  const sent = [];
  const result = await dispatchLedgerDestinations([destination("rejected"), destination("healthy")], {
    claim: async () => true,
    send: async (row) => {
      if (row.id === "rejected") {
        throw Object.assign(new Error("provider refused request"), { definitelyRejected: true, statusCode: 429 });
      }
      sent.push(row.id);
      return { messageId: "fake-healthy" };
    },
    markSent: async () => {},
    markFailed: async () => { throw new Error("synthetic ledger write outage"); },
    markUnknown: async () => {},
  });
  assert.deepEqual(sent, ["healthy"]);
  assert.equal(result.ledgerErrors, 1);
  assert.equal(result.failed, 0);
  assert.equal(result.sent, 1);
});
