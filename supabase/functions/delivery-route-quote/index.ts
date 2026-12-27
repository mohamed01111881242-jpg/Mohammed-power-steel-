import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });

function trustedRouteConfig() {
  let base = (Deno.env.get("ROUTE_DISTANCE_BASE_URL") ?? "").trim();
  while (base.endsWith("/")) base = base.slice(0, -1);
  const provider = (Deno.env.get("ROUTE_DISTANCE_PROVIDER") ?? "").trim();
  if (!base || !provider) throw new Error("Driving route provider is not configured.");
  const parsed = new URL(base);
  if (!["https:", "http:"].includes(parsed.protocol) || parsed.username || parsed.password) {
    throw new Error("Driving route provider configuration is invalid.");
  }
  return { base, provider };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization") ?? "";
  const token = authorization.toLowerCase().startsWith("bearer ")
    ? authorization.slice(7).trim()
    : authorization.trim();
  if (!token) return json({ error: "سجّل الدخول أولًا." }, 401);

  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anonKey || !serviceKey) return json({ error: "إعدادات خدمة التسعير غير مكتملة." }, 503);

  const userClient = createClient(url, anonKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user) return json({ error: "انتهت جلسة الدخول." }, 401);

  let payload: any;
  try { payload = await req.json(); } catch { return json({ error: "بيانات الطلب غير صحيحة." }, 400); }
  const requestId = String(payload?.delivery_request_id ?? "");
  const companyId = payload?.company_organization_id ? String(payload.company_organization_id) : null;
  if (!/^[0-9a-f-]{36}$/i.test(requestId) || (companyId && !/^[0-9a-f-]{36}$/i.test(companyId))) {
    return json({ error: "معرّف طلب التوصيل أو الشركة غير صحيح." }, 400);
  }

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: request, error: requestError } = await admin.from("service_requests")
    .select("id,created_by,request_type,is_public,status").eq("id", requestId).maybeSingle();
  if (requestError || !request || request.request_type !== "delivery") return json({ error: "طلب التوصيل غير موجود." }, 404);

  const isRequester = request.created_by === authData.user.id;
  let isCompanyManager = false;
  if (companyId) {
    const { data: org } = await admin.from("organizations").select("id,account_type").eq("id", companyId).maybeSingle();
    const { data: membership } = await admin.from("memberships").select("member_role")
      .eq("organization_id", companyId).eq("user_id", authData.user.id).maybeSingle();
    isCompanyManager = org?.account_type === "delivery_company" &&
      ["owner", "admin", "manager"].includes(String(membership?.member_role ?? ""));
  }
  if (companyId && !isCompanyManager) return json({ error: "لا يمكنك استخدام تعريفة شركة لا تديرها." }, 403);
  let isPartnerDispatch = false;
  if (companyId && isCompanyManager && request.status === "open") {
    const { data: partnerRequest } = await admin.from("restaurant_external_delivery_dispatch")
      .select("id").eq("delivery_request_id", requestId)
      .eq("delivery_organization_id", companyId).eq("status", "pending").maybeSingle();
    isPartnerDispatch = !!partnerRequest;
  }
  if (!isRequester && !(isCompanyManager && request.status === "open" &&
      (request.is_public === true || isPartnerDispatch))) {
    return json({ error: "ليس لديك صلاحية تسعير هذا الطلب." }, 403);
  }

  const { data: route, error: routeError } = await admin.from("delivery_route_details")
    .select("trip_type,pickup_address,pickup_latitude,pickup_longitude,dropoff_address,dropoff_latitude,dropoff_longitude")
    .eq("delivery_request_id", requestId).maybeSingle();
  if (routeError || !route) return json({ error: "بيانات الاستلام والتسليم غير مكتملة." }, 409);

  try {
    const { base, provider } = trustedRouteConfig();
    const coordinates = `${route.pickup_longitude},${route.pickup_latitude};${route.dropoff_longitude},${route.dropoff_latitude}`;
    const routeUrl = new URL(base + "/route/v1/driving/" + coordinates);
    routeUrl.searchParams.set("overview", "full");
    routeUrl.searchParams.set("geometries", "geojson");
    routeUrl.searchParams.set("alternatives", "false");
    routeUrl.searchParams.set("steps", "false");
    const routeResponse = await fetch(routeUrl, {
      headers: { "Accept": "application/json" },
      signal: AbortSignal.timeout(5000),
    });
    if (!routeResponse.ok) return json({ error: "تعذر حساب الطريق الآن. حاول مرة أخرى." }, 502);
    const routeData = await routeResponse.json();
    const road = routeData?.code === "Ok" ? routeData.routes?.[0] : null;
    if (!road || !Number.isFinite(road.distance) || road.distance <= 0 ||
        !Number.isFinite(road.duration) || road.duration < 0) {
      return json({ error: "لم يتم العثور على طريق صالح بين الموقعين." }, 422);
    }

    const distanceKm = Math.round((road.distance / 1000) * 100) / 100;
    const { data: priceRows, error: priceError } = await admin.rpc("calculate_delivery_price", {
      p_organization_id: companyId,
      p_trip_type: route.trip_type,
      p_road_distance_km: distanceKm,
    });
    if (priceError || !priceRows?.length) {
      return json({ error: "لا توجد تعريفة نشطة لهذه الشركة ونوع الرحلة. اطلب من الشركة أو إدارة معارف ضبط سعر الكيلومتر." }, 409);
    }
    const price = priceRows[0];
    const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString();
    const { data: quoteId, error: quoteSaveError } = await admin.rpc("save_delivery_route_quote", {
      p_delivery_request_id: requestId,
      p_organization_id: companyId,
      p_pricing_rule_id: price.pricing_rule_id,
      p_road_distance_km: distanceKm,
      p_delivery_fee_egp: price.delivery_fee_egp,
      p_quote_expires_at: expiresAt,
    });
    if (quoteSaveError) return json({ error: "تم حساب السعر لكن تعذر حفظ عرض الشركة بشكل مستقل." }, 500);

    return json({
      success: true,
      quote_id: quoteId,
      company_organization_id: companyId,
      trip_type: route.trip_type,
      road_distance_km: distanceKm,
      estimated_minutes: Math.ceil(road.duration / 60),
      base_fee_egp: price.base_fee_egp,
      price_per_km_egp: price.price_per_km_egp,
      minimum_fee_egp: price.minimum_fee_egp,
      delivery_fee_egp: price.delivery_fee_egp,
      quote_expires_at: expiresAt,
      route_geometry: isRequester ? road.geometry : null,
      route_provider: isRequester ? provider : null,
      note: "المسافة محسوبة على الطريق. السعر صالح لمدة 15 دقيقة، ويعاد حسابه عند تغيير المسار أو التعريفة.",
    });
  } catch (error) {
    console.error("Delivery route quote failed", error);
    return json({ error: "خدمة حساب المسار غير متاحة حاليًا." }, 503);
  }
});
