import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
const isUuid = (value: unknown) => typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
const coordinate = (value: unknown, min: number, max: number) =>
  typeof value === "number" && Number.isFinite(value) && value >= min && value <= max;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "سجّل الدخول أولًا." }, 401);
  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const routeBase = String(Deno.env.get("ROUTE_DISTANCE_BASE_URL") ?? "").trim().replace(/\/+$/, "");
  const routeProvider = String(Deno.env.get("ROUTE_DISTANCE_PROVIDER") ?? "").trim();
  if (!url || !anonKey || !serviceKey || !routeBase || !routeProvider) {
    return json({ error: "خدمة حساب مسافة الطريق غير مهيأة بعد." }, 503);
  }

  const userClient = createClient(url, anonKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user) return json({ error: "انتهت جلسة الدخول." }, 401);

  let payload: any;
  try { payload = await req.json(); } catch { return json({ error: "بيانات العنوان غير صحيحة." }, 400); }
  const restaurantId = payload?.restaurant_organization_id;
  const lat = payload?.dropoff_latitude;
  const lng = payload?.dropoff_longitude;
  if (!isUuid(restaurantId) || !coordinate(lat, -90, 90) || !coordinate(lng, -180, 180)) {
    return json({ error: "حدد المطعم وموقع التسليم الصحيح على الخريطة." }, 400);
  }

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const [{ data: restaurant }, { data: pickup }, { data: policy }] = await Promise.all([
    admin.from("organizations").select("id,account_type,is_listed").eq("id", restaurantId).maybeSingle(),
    admin.from("restaurant_delivery_pickup_locations")
      .select("pickup_address,pickup_city,pickup_latitude,pickup_longitude,gps_accuracy_m,location_version")
      .eq("restaurant_organization_id", restaurantId).maybeSingle(),
    admin.from("organization_delivery_pricing_policies")
      .select("enabled,base_fee_piasters,included_km,per_extra_km_piasters,minimum_fee_piasters,maximum_fee_piasters,maximum_distance_km,policy_version")
      .eq("organization_id", restaurantId).maybeSingle(),
  ]);
  if (!restaurant || restaurant.account_type !== "restaurant" || restaurant.is_listed !== true) {
    return json({ error: "المطعم غير متاح حاليًا." }, 404);
  }
  if (!pickup || !Number.isFinite(Number(pickup.gps_accuracy_m)) || Number(pickup.gps_accuracy_m) > 100) {
    return json({ error: "المطعم لم يثبت موقع الاستلام بدقة كافية بعد." }, 409);
  }
  if (!policy || policy.enabled !== true) return json({ error: "تعريفة التوصيل غير مفعلة لهذا المطعم." }, 409);

  try {
    const base = new URL(routeBase);
    const routeUrl = new URL(`/route/v1/driving/${pickup.pickup_longitude},${pickup.pickup_latitude};${lng},${lat}`, base);
    routeUrl.searchParams.set("overview", "false");
    routeUrl.searchParams.set("alternatives", "false");
    routeUrl.searchParams.set("steps", "false");
    const routeResponse = await fetch(routeUrl, {
      headers: { accept: "application/json" },
      signal: AbortSignal.timeout(8000),
    });
    if (!routeResponse.ok) return json({ error: "تعذر حساب مسافة الطريق الآن." }, 502);
    const routeData = await routeResponse.json();
    const route = routeData?.code === "Ok" ? routeData.routes?.[0] : null;
    const meters = Number(route?.distance);
    const seconds = Number(route?.duration);
    if (!Number.isFinite(meters) || meters <= 0 || !Number.isFinite(seconds) || seconds < 0) {
      return json({ error: "لم يتم العثور على طريق صالح لهذا العنوان." }, 422);
    }

    const distanceKm = meters / 1000;
    const includedKm = Number(policy.included_km);
    const maxDistanceKm = Number(policy.maximum_distance_km);
    const baseFee = Number(policy.base_fee_piasters);
    const perExtraKm = Number(policy.per_extra_km_piasters);
    const minFee = Number(policy.minimum_fee_piasters);
    const maxFee = policy.maximum_fee_piasters == null ? Number.POSITIVE_INFINITY : Number(policy.maximum_fee_piasters);
    if (![includedKm, maxDistanceKm, baseFee, perExtraKm, minFee].every(Number.isFinite) ||
        includedKm < 0 || maxDistanceKm <= 0 || baseFee < 0 || perExtraKm < 0 || minFee < 0 ||
        (Number.isFinite(maxFee) && maxFee < minFee)) {
      return json({ error: "إعدادات تعريفة التوصيل غير صالحة." }, 409);
    }
    if (distanceKm > maxDistanceKm) return json({ error: "عنوان التسليم خارج نطاق خدمة هذا المطعم." }, 422);
    const extraKm = Math.max(0, Math.ceil(distanceKm - includedKm));
    const rawFee = baseFee + extraKm * perExtraKm;
    const feePiasters = Math.min(maxFee, Math.max(minFee, rawFee));
    if (!Number.isSafeInteger(feePiasters)) return json({ error: "تعذر اعتماد قيمة رسوم التوصيل." }, 409);

    const quotedAt = new Date();
    const expiresAt = new Date(quotedAt.getTime() + 10 * 60 * 1000);
    const policySnapshot = {
      version: Number(policy.policy_version),
      baseFeePiasters: baseFee,
      includedKm,
      perExtraKmPiasters: perExtraKm,
      minimumFeePiasters: minFee,
      maximumFeePiasters: Number.isFinite(maxFee) ? maxFee : null,
      maximumDistanceKm: maxDistanceKm,
    };
    const { data: saved, error: saveError } = await admin.from("restaurant_delivery_quotes").insert({
      customer_user_id: authData.user.id,
      restaurant_organization_id: restaurantId,
      pickup_location_version: pickup.location_version,
      pickup_latitude: pickup.pickup_latitude,
      pickup_longitude: pickup.pickup_longitude,
      dropoff_latitude: lat,
      dropoff_longitude: lng,
      route_distance_meters: Math.ceil(meters),
      route_duration_seconds: Math.ceil(seconds),
      route_provider: routeProvider,
      route_version: "driving-route-v1",
      policy_version: policy.policy_version,
      policy_snapshot: policySnapshot,
      delivery_fee_piasters: feePiasters,
      quoted_at: quotedAt.toISOString(),
      expires_at: expiresAt.toISOString(),
    }).select("id").single();
    if (saveError || !saved?.id) return json({ error: "تم الحساب لكن تعذر حفظ عرض السعر الآمن." }, 500);

    return json({
      success: true,
      quote_id: saved.id,
      road_distance_km: Number((meters / 1000).toFixed(3)),
      estimated_minutes: Math.ceil(seconds / 60),
      delivery_fee_piasters: feePiasters,
      delivery_fee_egp: Number((feePiasters / 100).toFixed(2)),
      currency: "EGP",
      policy_version: policy.policy_version,
      pickup_location_version: pickup.location_version,
      quote_expires_at: expiresAt.toISOString(),
    });
  } catch (error) {
    console.error("Restaurant delivery quote failed", error);
    return json({ error: "خدمة حساب مسافة الطريق غير متاحة حاليًا." }, 502);
  }
});
