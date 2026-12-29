// Destination-scoped orchestration contract. The persistence adapter must implement
// atomic claim and durable state transitions; this module never assumes exactly-once delivery.
export async function dispatchLedgerDestinations(destinations, {
  claim,
  send,
  markSent,
  markFailed,
  markUnknown,
  removeExpired = async () => {},
  maxAttempts = 5,
}) {
  const result = { claimed: 0, sent: 0, failed: 0, unknown: 0, expired: 0, skipped: 0 };

  for (const destination of destinations) {
    const acquired = await claim(destination, { maxAttempts });
    if (!acquired) {
      result.skipped += 1;
      continue;
    }
    result.claimed += 1;

    let receipt;
    try {
      receipt = await send(destination);
    } catch (providerError) {
      const statusCode = Number(providerError?.statusCode || providerError?.status || 0);
      const message = String(providerError?.message || providerError || "Provider request failed").slice(0, 700);

      if (statusCode === 404 || statusCode === 410) {
        await removeExpired(destination);
        await markFailed(destination, {
          message,
          retryable: false,
          terminal: true,
          reason: "destination_expired",
          maxAttempts,
        });
        result.expired += 1;
      } else if (providerError?.definitelyRejected === true) {
        await markFailed(destination, {
          message,
          retryable: true,
          terminal: false,
          reason: "provider_rejected",
          maxAttempts,
        });
        result.failed += 1;
      } else {
        // Network errors/timeouts are ambiguous: the provider may have accepted the request.
        await markUnknown(destination, {
          message,
          reason: "provider_outcome_ambiguous",
        });
        result.unknown += 1;
      }
      continue;
    }

    try {
      await markSent(destination, receipt);
      result.sent += 1;
    } catch (databaseError) {
      // The provider accepted the request, but durable acknowledgement failed.
      // Quarantine it as unknown; never turn this into an automatic resend.
      await markUnknown(destination, {
        message: String(databaseError?.message || databaseError || "Could not persist provider acknowledgement").slice(0, 700),
        reason: "acknowledgement_persistence_failed",
        providerAccepted: true,
        receipt,
      });
      result.unknown += 1;
    }
  }

  return result;
}
