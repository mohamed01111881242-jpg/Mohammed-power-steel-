const DEFAULT_TIMEOUT_MS = 5000;
function validCoordinate(value, min, max, label) {
  const n=Number(value);
  if(!Number.isFinite(n)||n<min||n>max) throw new Error("Invalid "+label+".");
  return n;
}
export async function getDrivingRoadRoute({origin,destination,env=process.env,fetchImpl=fetch,timeoutMs=DEFAULT_TIMEOUT_MS}) {
  // This function is intended for trusted server execution only. Never expose
  // the route provider URL or accept a distance supplied by the browser.
  const base=String(env.ROUTE_DISTANCE_BASE_URL||"").trim().replace(/\/+$/,"");
  if(!base) throw new Error("Driving route provider is not configured.");
  const provider=String(env.ROUTE_DISTANCE_PROVIDER||"osrm-compatible").trim();
  const originLat=validCoordinate(origin?.latitude,-90,90,"origin latitude");
  const originLng=validCoordinate(origin?.longitude,-180,180,"origin longitude");
  const destLat=validCoordinate(destination?.latitude,-90,90,"destination latitude");
  const destLng=validCoordinate(destination?.longitude,-180,180,"destination longitude");
  const url=new URL(base+"/route/v1/driving/"+originLng+","+originLat+";"+destLng+","+destLat);
  url.searchParams.set("overview","false");
  url.searchParams.set("alternatives","false");
  url.searchParams.set("steps","false");
  const controller=new AbortController();
  const timer=setTimeout(()=>controller.abort(),Math.max(250,Math.min(Number(timeoutMs)||DEFAULT_TIMEOUT_MS,15000)));
  try {
    const response=await fetchImpl(url,{method:"GET",headers:{accept:"application/json"},signal:controller.signal});
    if(!response?.ok) throw new Error("Driving route provider returned HTTP "+(response?.status??"unknown")+".");
    const payload=await response.json();
    const route=payload?.routes?.[0];
    const meters=Number(route?.distance);
    const duration=Number(route?.duration);
    if(payload?.code!=="Ok"||!Number.isFinite(meters)||meters<=0||!Number.isFinite(duration)||duration<0) {
      throw new Error("Driving route provider returned no valid road route.");
    }
    return Object.freeze({profile:"driving",distanceSource:"road_route",distanceMeters:meters,
      durationSeconds:duration,provider,routeVersion:"osrm-route-v1"});
  } catch(error) {
    if(error?.name==="AbortError") throw new Error("Driving route calculation timed out.");
    throw error;
  } finally { clearTimeout(timer); }
}
