/**
 * Customer checkout price summary.
 * Monetary values are integer Egyptian piastres. deliveryQuote must be returned
 * by the trusted server quote endpoint; this helper is presentation-only and
 * never authorizes or persists an order.
 */
export function buildCheckoutPriceSummary({
  foodSubtotalPiasters,
  addonsSubtotalPiasters = 0,
  serviceFeePiasters,
  deliveryQuote
}) {
  const amounts = {foodSubtotalPiasters, addonsSubtotalPiasters, serviceFeePiasters};
  for (const [name, value] of Object.entries(amounts)) {
    if (!Number.isSafeInteger(value) || value < 0) {
      throw new Error(`Invalid checkout amount: ${name}`);
    }
  }
  const foodAndAddonsPiasters = foodSubtotalPiasters + addonsSubtotalPiasters;
  if (!deliveryQuote) {
    return {
      currency: "EGP",
      foodSubtotalPiasters,
      addonsSubtotalPiasters,
      serviceFeePiasters,
      deliveryFeePiasters: null,
      distanceMeters: null,
      distanceSource: null,
      totalPiasters: null,
      readyToConfirm: false,
      pendingReason: "delivery_quote_required"
    };
  }
  if (
    deliveryQuote.distanceSource !== "road_route" ||
    deliveryQuote.distanceMethod !== "driving_road_route" ||
    !Number.isSafeInteger(deliveryQuote.distanceMeters) ||
    deliveryQuote.distanceMeters <= 0 ||
    !Number.isSafeInteger(deliveryQuote.feePiasters) ||
    deliveryQuote.feePiasters < 0
  ) {
    throw new Error("A verified driving-road delivery quote is required.");
  }
  const totalPiasters =
    foodAndAddonsPiasters + serviceFeePiasters + deliveryQuote.feePiasters;
  if (!Number.isSafeInteger(totalPiasters)) {
    throw new Error("Checkout total exceeds the supported amount.");
  }
  return {
    currency: "EGP",
    foodSubtotalPiasters,
    addonsSubtotalPiasters,
    serviceFeePiasters,
    deliveryFeePiasters: deliveryQuote.feePiasters,
    distanceMeters: deliveryQuote.distanceMeters,
    distanceSource: deliveryQuote.distanceSource,
    totalPiasters,
    readyToConfirm: true,
    pendingReason: null
  };
}
