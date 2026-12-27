export function validateDrivingRoute(route) {
  if (!route || route.profile !== "driving" || route.distanceSource !== "road_route") throw new Error("Verified driving-road route required; straight-line distance is rejected.");
  const meters=Number(route.distanceMeters);
  if (!Number.isFinite(meters)||meters<=0) throw new Error("Invalid route distance.");
  if (!route.provider||!route.routeVersion) throw new Error("Route provider and version are required.");
  return {distanceMeters:Math.ceil(meters),distanceKm:meters/1000,provider:String(route.provider),routeVersion:String(route.routeVersion)};
}
export function calculateDeliveryQuote({route,policy,organizationId,now=new Date()}) {
  if (!policy||policy.enabled!==true) throw new Error("Delivery pricing is not enabled for this organization.");
  if (!organizationId||policy.organizationId!==organizationId) throw new Error("Delivery pricing policy does not belong to this organization.");
  const r=validateDrivingRoute(route);
  const includedKm=Number(policy.includedKm),perExtraKmPiasters=Number(policy.perExtraKmPiasters),baseFeePiasters=Number(policy.baseFeePiasters);
  const minimumFeePiasters=Number(policy.minimumFeePiasters??0),maximumDistanceKm=Number(policy.maximumDistanceKm);
  const maximumFeePiasters=policy.maximumFeePiasters==null?Infinity:Number(policy.maximumFeePiasters);
  if (![includedKm,perExtraKmPiasters,baseFeePiasters,minimumFeePiasters,maximumDistanceKm].every(Number.isFinite)
    ||includedKm<0||perExtraKmPiasters<0||baseFeePiasters<0||minimumFeePiasters<0||maximumDistanceKm<=0
    ||(Number.isFinite(maximumFeePiasters)&&maximumFeePiasters<minimumFeePiasters)) throw new Error("Invalid delivery pricing policy.");
  if(r.distanceKm>maximumDistanceKm) throw new Error("Delivery address is outside this organization's service range.");
  const billableExtraKm=Math.max(0,Math.ceil(r.distanceKm-includedKm));
  const rawFee=baseFeePiasters+billableExtraKm*perExtraKmPiasters;
  const feePiasters=Math.min(maximumFeePiasters,Math.max(minimumFeePiasters,rawFee));
  return Object.freeze({organizationId,currency:"EGP",distanceKm:Number(r.distanceKm.toFixed(3)),distanceMeters:r.distanceMeters,
    includedKm,billableExtraKm,baseFeePiasters,perExtraKmPiasters,minimumFeePiasters,feePiasters,
    feeEgp:Number((feePiasters/100).toFixed(2)),policyVersion:String(policy.version??"1"),
    routeProvider:r.provider,routeVersion:r.routeVersion,distanceMethod:"driving_road_route",quotedAt:new Date(now).toISOString()});
}
