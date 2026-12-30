import test from "node:test";
import assert from "node:assert/strict";
import {buildCheckoutPriceSummary} from "../../src/checkout-price-summary.mjs";

const quote={distanceSource:"road_route",distanceMethod:"driving_road_route",distanceMeters:6000,feePiasters:3100};

test("calculates the COD total in integer piastres for the 6 km example",()=>{
 const s=buildCheckoutPriceSummary({foodSubtotalPiasters:17000,addonsSubtotalPiasters:2500,serviceFeePiasters:1000,deliveryQuote:quote});
 assert.equal(s.foodSubtotalPiasters,17000);
 assert.equal(s.addonsSubtotalPiasters,2500);
 assert.equal(s.serviceFeePiasters,1000);
 assert.equal(s.deliveryFeePiasters,3100);
 assert.equal(s.totalPiasters,23600);
 assert.equal(s.readyToConfirm,true);
});

test("does not invent a delivery fee or final total before a server quote exists",()=>{
 const s=buildCheckoutPriceSummary({foodSubtotalPiasters:17000,addonsSubtotalPiasters:2500,serviceFeePiasters:1000,deliveryQuote:null});
 assert.equal(s.deliveryFeePiasters,null);
 assert.equal(s.totalPiasters,null);
 assert.equal(s.readyToConfirm,false);
 assert.equal(s.pendingReason,"delivery_quote_required");
});

test("rejects straight-line or unverified distance quotes",()=>{
 assert.throws(()=>buildCheckoutPriceSummary({foodSubtotalPiasters:17000,serviceFeePiasters:1000,deliveryQuote:{...quote,distanceSource:"straight_line"}}),/verified driving-road/);
 assert.throws(()=>buildCheckoutPriceSummary({foodSubtotalPiasters:17000,serviceFeePiasters:1000,deliveryQuote:{...quote,distanceMethod:"browser_distance"}}),/verified driving-road/);
});

test("rejects client-shaped non-integer and negative money values",()=>{
 assert.throws(()=>buildCheckoutPriceSummary({foodSubtotalPiasters:17000.5,serviceFeePiasters:1000,deliveryQuote:quote}),/Invalid checkout amount/);
 assert.throws(()=>buildCheckoutPriceSummary({foodSubtotalPiasters:17000,serviceFeePiasters:-1,deliveryQuote:quote}),/Invalid checkout amount/);
});

test("rejects malformed delivery fee and distance",()=>{
 assert.throws(()=>buildCheckoutPriceSummary({foodSubtotalPiasters:17000,serviceFeePiasters:1000,deliveryQuote:{...quote,feePiasters:-1}}),/verified driving-road/);
 assert.throws(()=>buildCheckoutPriceSummary({foodSubtotalPiasters:17000,serviceFeePiasters:1000,deliveryQuote:{...quote,distanceMeters:0}}),/verified driving-road/);
});
