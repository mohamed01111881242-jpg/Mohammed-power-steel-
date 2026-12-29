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
      failure.acceptedBeforeFailure = accepted;
      failure.expiredBeforeFailure = expired;
      throw failure;
    }
  }

  return { accepted, expired };
}
