import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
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
  let requestId = String(payload?.delivery_request_id ?? "");
  const foodOrderId = String(payload?.food_order_request_id ?? "");
  const companyId = payload?.company_organization_id ? String(payload.company_organization_id) : null;
  if ((!requestId && !foodOrderId) ||
      (requestId && !/^[0-9a-f-]{36}$/i.test(requestId)) ||
      (foodOrderId && !/^[0-9a-f-]{36}$/i.test(foodOrderId)) ||
      (companyId && !/^[0-9a-f-]{36}$/i.test(companyId))) {
    return json({ error: "معرّف طلب التوصيل أو طلب الطعام أو الشركة غير صحيح." }, 400);
  }

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  if (foodOrderId) {
    const { data: foodOrder } = await admin.from("service_requests")
      .select("id,created_by,request_type")
      .eq("id", foodOrderId).maybeSingle();
    if (foodOrder?.request_type !== "food_order" || foodOrder.created_by !== authData.user.id) {
      return json({ error: "لا يمكنك طلب تسعير توصيل طلب لا تملكه." }, 403);
    }
    const { data: deliveryTask } = await admin.from("service_requests")
      .select("id")
      .eq("parent_request_id", foodOrderId)
      .eq("request_type", "delivery")
      .order("created_at", { ascending: false })
      .limit(1).maybeSingle();
    if (!deliveryTask?.id) return json({ error: "مهمة التوصيل لم تُنشأ بعد." }, 409);
    requestId = deliveryTask.id;
  }
  const { data: request, error: requestError } = await admin.from("service_requests")
    .select("id,created_by,request_type,is_public,status,parent_request_id,delivery_fee_egp").eq("id", requestId).maybeSingle();
  if (requestError || !request || request.request_type !== "delivery") return json({ error: "طلب التوصيل غير موجود." }, 404);

  let isFoodOrderCustomer = false;
  if (request.parent_request_id) {
    const { data: parentOrder } = await admin.from("service_requests")
      .select("id,created_by,request_type")
      .eq("id", request.parent_request_id).maybeSingle();
    isFoodOrderCustomer = parentOrder?.request_type === "food_order" &&
      parentOrder.created_by === authData.user.id;
  }
  const isRequester = request.created_by === authData.user.id || isFoodOrderCustomer;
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
  if (request.delivery_fee_egp !== null && request.delivery_fee_egp !== undefined) {
    return json({ error: "تم اعتماد أجرة التوصيل لهذا الطلب بالفعل. لا يمكن إصدار سعر جديد بعد الموافقة." }, 409);
  }
  if (!["open", "in_progress"].includes(String(request.status))) {
    return json({ error: "لا يمكن تسعير مهمة توصيل مغلقة أو مكتملة." }, 409);
  }

  const { data: route, error: routeError } = await admin.from("delivery_route_details")
    .select("trip_type,pickup_address,pickup_latitude,pickup_longitude,dropoff_address,dropoff_latitude,dropoff_longitude")
    .eq("delivery_request_id", requestId).maybeSingle();
  if (routeError || !route) return json({ error: "بيانات الاستلام والتسليم غير مكتملة." }, 409);

  try {
    const coordinates = `${route.pickup_longitude},${route.pickup_latitude};${route.dropoff_longitude},${route.dropoff_latitude}`;
    const routeResponse = await fetch(`https://router.project-osrm.org/route/v1/driving/${coordinates}?overview=full&geometries=geojson`, {
      headers: { "Accept": "application/json" },
      signal: AbortSignal.timeout(12000),
    });
    if (!routeResponse.ok) return json({ error: "تعذر حساب الطريق الآن. حاول مرة أخرى." }, 502);
    const routeData = await routeResponse.json();
    const road = routeData?.code === "Ok" ? routeData.routes?.[0] : null;
    if (!road || !Number.isFinite(road.distance) || road.distance <= 0) {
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
    // Persist the trusted OSRM route snapshot before inserting its quote.
    // The route-change trigger invalidates previous quotes on this update.
    const routeSnapshot = {
      road_distance_meters: Math.round(road.distance),
      road_duration_seconds: Math.ceil(road.duration),
      route_geometry: road.geometry,
      route_provider: "osrm",
    };
    const { error: routeSnapshotError } = await admin.from("delivery_route_details")
      .update(routeSnapshot).eq("delivery_request_id", requestId);
    if (routeSnapshotError) return json({ error: "تم حساب الطريق لكن تعذر حفظ تفاصيله بأمان." }, 500);

    // Route-change trigger intentionally clears all previous quote metadata. Save the
    // new quote snapshot in a separate update after that invalidation has completed.
    const quoteSnapshot = {
      quoted_delivery_fee_egp: price.delivery_fee_egp,
      pricing_rule_id: price.pricing_rule_id,
      quote_created_at: new Date().toISOString(),
      quote_expires_at: expiresAt,
    };
    const { error: quoteSnapshotError } = await admin.from("delivery_route_details")
      .update(quoteSnapshot).eq("delivery_request_id", requestId);
    if (quoteSnapshotError) return json({ error: "تم حفظ الطريق لكن تعذر تثبيت عرض السعر الحالي." }, 500);

    const saveQuoteRpc = isFoodOrderCustomer
      ? "save_customer_food_delivery_route_quote"
      : "save_delivery_route_quote";
    const { data: quoteId, error: quoteSaveError } = await admin.rpc(saveQuoteRpc, {
      p_delivery_request_id: requestId,
      p_organization_id: companyId,
      p_pricing_rule_id: price.pricing_rule_id,
      p_road_distance_km: distanceKm,
      p_delivery_fee_egp: price.delivery_fee_egp,
      p_quote_expires_at: expiresAt,
    });
    if (quoteSaveError) return json({ error: "تم حساب السعر لكن تعذر حفظ عرض أجرة التوصيل بشكل آمن." }, 500);

    // The exact route geometry is returned only to the customer who created the request.
    // A company receives distance and price only while a public request is open or it is an active partner recipient.

    return json({
      success: true,
      quote_id: isFoodOrderCustomer ? null : quoteId,
      quote_token: isFoodOrderCustomer ? quoteId : null,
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
      route_provider: isRequester ? "osrm" : null,
      note: "المسافة محسوبة على الطريق. السعر صالح لمدة 15 دقيقة، ويعاد حسابه عند تغيير المسار أو التعريفة.",
    });
  } catch (error) {
    console.error("Delivery route quote failed", error);
    return json({ error: "خدمة حساب المسار غير متاحة حاليًا." }, 502);
  }
});
