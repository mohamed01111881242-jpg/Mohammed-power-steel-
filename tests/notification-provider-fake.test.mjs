import test from "node:test";
import assert from "node:assert/strict";
import { deliverPushFanout } from "../supabase/functions/maaref-notification-dispatcher/delivery-runtime.mjs";

const sub = (id) => ({ id, endpoint: `https://push.invalid/${id}` });

test("fake Push provider accepts every subscription and returns exact counts", async () => {
  const sent = [];
  const removed = [];
  const result = await deliverPushFanout([sub("a"), sub("b")], "payload", {
    send: async (subscription, payload) => { sent.push([subscription.id, payload]); },
    removeExpired: async (subscription) => { removed.push(subscription.id); },
  });
  assert.deepEqual(result, { accepted: 2, expired: 0 });
  assert.deepEqual(sent, [["a", "payload"], ["b", "payload"]]);
  assert.deepEqual(removed, []);
});

test("fake provider treats expired 404/410 subscriptions as cleanup, not whole-job failure", async () => {
  const removed = [];
  const result = await deliverPushFanout([sub("gone"), sub("active")], "payload", {
    send: async (subscription) => {
      if (subscription.id === "gone") throw Object.assign(new Error("expired"), { statusCode: 410 });
    },
    removeExpired: async (subscription) => { removed.push(subscription.id); },
  });
  assert.deepEqual(result, { accepted: 1, expired: 1 });
  assert.deepEqual(removed, ["gone"]);
});

test("fake provider transient failure surfaces accepted partial fan-out instead of hiding it", async () => {
  const sent = [];
  await assert.rejects(
    deliverPushFanout([sub("accepted-first"), sub("fails-second")], "payload", {
      send: async (subscription) => {
        if (subscription.id === "fails-second") throw Object.assign(new Error("temporary outage"), { statusCode: 503 });
        sent.push(subscription.id);
      },
      removeExpired: async () => {},
    }),
    (error) => {
      assert.equal(error.message, "temporary outage");
      assert.equal(error.acceptedBeforeFailure, 1);
      assert.deepEqual(sent, ["accepted-first"]);
      return true;
    },
  );
});

test("failed expired-subscription cleanup fails closed", async () => {
  await assert.rejects(
    deliverPushFanout([sub("gone")], "payload", {
      send: async () => { throw Object.assign(new Error("expired"), { statusCode: 404 }); },
      removeExpired: async () => { throw new Error("database delete failed"); },
    }),
    /database delete failed/,
  );
});
