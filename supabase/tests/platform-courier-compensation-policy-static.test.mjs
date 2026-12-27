import assert from "node:assert/strict";

const gross = 14000; // EGP 140.00, piasters
const maarefRateBps = 1500;
const courierRateBps = 8500;
const incentive = 400; // EGP 4.00, piasters
const maarefShare = Math.round(gross * maarefRateBps / 10000);
const courierEarning = gross - maarefShare; // remainder guarantees exact reconciliation
const courierEntitlement = courierEarning + incentive;

assert.equal(maarefShare, 2100, "15% of EGP 140 must be EGP 21");
assert.equal(courierEarning, 11900, "85% of EGP 140 must be EGP 119");
assert.equal(courierEntitlement, 12300, "Courier entitlement must include the EGP 4 incentive");
assert.equal(maarefShare + courierEarning, gross, "15% + 85% must reconcile to gross delivery fee");

// Odd piaster values must never create a one-piaster over/under allocation.
for (const smallGross of [1, 3, 5, 10, 11, 101]) {
  const platform = Math.round(smallGross * maarefRateBps / 10000);
  const courier = smallGross - platform;
  assert.equal(platform + courier, smallGross, `Shares must reconcile for ${smallGross} piasters`);
}

// The 15% remittance is not deducted again from the courier entitlement.
assert.equal(courierEntitlement, 12300);
assert.notEqual(courierEntitlement - maarefShare, 12300 - maarefShare,
  "No second 15% deduction may be applied to courier entitlement");

// EGP 2 per product unit; cap at EGP 12 only when product subtotal is below EGP 1,000.
const unitFee = (units, subtotalPiasters) => subtotalPiasters < 100000
  ? Math.min(units * 200, 1200)
  : units * 200;
assert.equal(unitFee(1, 99999), 200, "One unit below EGP 1,000 is EGP 2");
assert.equal(unitFee(2, 17000), 400);
assert.equal(unitFee(6, 17000), 1200, "Six units below EGP 1,000 reach the EGP 12 cap");
assert.equal(unitFee(7, 17000), 1200);
assert.equal(unitFee(2, 100000), 400, "Exactly EGP 1,000 has no cap");
assert.equal(unitFee(7, 120000), 1400, "At/above EGP 1,000 the per-unit fee has no cap");
assert.equal(unitFee(10, 120000), 2000, "High-value order fee remains EGP 2 per unit");

console.log("Platform courier compensation arithmetic contract passed.");
