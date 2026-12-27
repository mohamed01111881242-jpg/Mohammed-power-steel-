import {calculateDeliveryQuote} from "../delivery-road-pricing.mjs";
import {getDrivingRoadRoute} from "./driving-route-adapter.mjs";

/**
 * Trusted server-side quote orchestration.
 * The browser may request a quote, but its distance, provider, fee and policy
 * fields are deliberately never accepted as inputs to this function.
 */
export async function createTrustedDeliveryQuote({
  organizationId, origin, destination, loadPolicy, env, fetchImpl, timeoutMs, now
}) {
  if (typeof organizationId !== "string" || !organizationId.trim()) {
    throw new Error("A delivery organization is required.");
  }
  if (typeof loadPolicy !== "function") {
    throw new Error("A trusted server-side pricing policy loader is required.");
  }
  const policy = await loadPolicy(organizationId);
  if (!policy || policy.organizationId !== organizationId) {
    throw new Error("No pricing policy exists for this delivery organization.");
  }
  const route = await getDrivingRoadRoute({
    origin, destination, env, fetchImpl, timeoutMs
  });
  return calculateDeliveryQuote({
    route, policy, organizationId, now
  });
}
