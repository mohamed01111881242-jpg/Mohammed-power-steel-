import assert from "node:assert/strict";

const gross = 14000; // EGP 140.00, piasters
const maarefRateBps = 1500;
const courierRateBps = 8500;
const incentive = 400; // EGP 4.00, piasters
const maarefShare = Math.round(gross * maarefRateBps / 10000);
const courierEarning = Math.round(gross * courierRateBps / 10000);
const courierEntitlement = courierEarning + incentive;

assert.equal(maarefShare, 2100, "15% of EGP 140 must be EGP 21");
assert.equal(courierEarning, 11900, "85% of EGP 140 must be EGP 119");
assert.equal(courierEntitlement, 12300, "Courier entitlement must include the EGP 4 incentive");
assert.equal(maarefShare + courierEarning, gross, "15% + 85% must reconcile to gross delivery fee");

// The 15% remittance is not deducted again from the courier entitlement.
assert.equal(courierEntitlement, 12300);
assert.notEqual(courierEntitlement - maarefShare, 12300 - maarefShare,
  "No second 15% deduction may be applied to courier entitlement");

// Separate product-unit fee: EGP 2 per unit, capped at EGP 12 only below EGP 1,000 subtotal.
const unitFee = (units, subtotalPiasters) => subtotalPiasters < 100000
  ? Math.min(units * 200, 1200)
  : null; // deliberately unresolved until the admin confirms the >= EGP 1,000 policy
assert.equal(unitFee(2, 17000), 400);
assert.equal(unitFee(7, 17000), 1200);
assert.equal(unitFee(2, 100000), null);
assert.equal(unitFee(2, 120000), null);

console.log("Platform courier compensation arithmetic contract passed.");
