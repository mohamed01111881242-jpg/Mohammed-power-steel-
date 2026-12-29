import test from "node:test";
import assert from "node:assert/strict";
import { deliverPushFanout, sendWhatsAppTemplate } from "../supabase/functions/maaref-notification-dispatcher/delivery-runtime.mjs";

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

test("fake WhatsApp provider receives a normalized recipient and approved template payload", async () => {
  let request;
  const result = await sendWhatsAppTemplate({
    phone: "+20 (100) 123-4567",
    title: "موعد جديد",
    body: "تم تأكيد الحجز",
    targetPath: "/bookings/42",
    token: "fake-token",
    phoneId: "fake-phone-id",
    template: "maaref_notice",
    language: "ar",
    version: "v99.0",
    baseUrl: "https://maaref.invalid",
    fetchImpl: async (url, options) => {
      request = { url, options };
      return { ok: true, status: 200, text: async () => JSON.stringify({ messages: [{ id: "wamid.fake-42" }] }) };
    },
  });
  assert.deepEqual(result, { accepted: true, status: 200, messageId: "wamid.fake-42" });
  assert.equal(request.url, "https://graph.facebook.com/v99.0/fake-phone-id/messages");
  assert.equal(request.options.headers.Authorization, "Bearer fake-token");
  const payload = JSON.parse(request.options.body);
  assert.equal(payload.to, "201001234567");
  assert.equal(payload.template.name, "maaref_notice");
  assert.equal(payload.template.language.code, "ar");
  assert.equal(payload.template.components[0].parameters[2].text, "https://maaref.invalid/bookings/42");
});

test("successful WhatsApp response without parseable receipt remains accepted with null message ID", async () => {
  const result = await sendWhatsAppTemplate({
    phone: "201000000000", title: "t", body: "b", targetPath: "/",
    token: "fake-token", phoneId: "fake-id", template: "approved",
    version: "v99.0", baseUrl: "https://maaref.invalid",
    fetchImpl: async () => ({ ok: true, status: 200, text: async () => "not-json" }),
  });
  assert.deepEqual(result, { accepted: true, status: 200, messageId: null });
});

test("fake WhatsApp provider surfaces provider rejection without making a real request", async () => {
  await assert.rejects(
    sendWhatsAppTemplate({
      phone: "201000000000", title: "t", body: "b", targetPath: "/",
      token: "fake-token", phoneId: "fake-id", template: "approved",
      version: "v99.0", baseUrl: "https://maaref.invalid",
      fetchImpl: async () => ({ ok: false, status: 429, text: async () => "synthetic rate limit" }),
    }),
    /WhatsApp API returned HTTP 429: synthetic rate limit/,
  );
});

test("WhatsApp provider fails closed when required configuration is missing", async () => {
  await assert.rejects(
    sendWhatsAppTemplate({
      phone: "201000000000", title: "t", body: "b", targetPath: "/",
      token: "", phoneId: "fake-id", template: "approved",
      version: "v99.0", baseUrl: "https://maaref.invalid",
      fetchImpl: async () => { throw new Error("must not call provider"); },
    }),
    /secrets or approved template are not configured/,
  );
});

test("Push classifies explicit client rejection as definite but server failure as ambiguous", async () => {
  for (const [statusCode, expected] of [[429, true], [400, true], [503, false], [408, false]]) {
    await assert.rejects(
      deliverPushFanout([sub("one")], "payload", {
        send: async () => { throw Object.assign(new Error("provider response"), { statusCode }); },
        removeExpired: async () => {},
      }),
      (error) => {
        assert.equal(error.statusCode, statusCode);
        assert.equal(error.definitelyRejected, expected);
        return true;
      },
    );
  }
});

test("WhatsApp marks explicit rejection retryable and leaves timeout/server outcomes ambiguous", async () => {
  for (const [status, expected] of [[429, true], [400, true], [503, false], [408, false]]) {
    await assert.rejects(
      sendWhatsAppTemplate({
        phone: "201000000000", title: "t", body: "b", targetPath: "/",
        token: "fake-token", phoneId: "fake-id", template: "approved",
        version: "v99.0", baseUrl: "https://maaref.invalid",
        fetchImpl: async () => ({ ok: false, status, text: async () => "synthetic rejection" }),
      }),
      (error) => {
        assert.equal(error.statusCode, status);
        assert.equal(error.definitelyRejected, expected);
        return true;
      },
    );
  }
});
