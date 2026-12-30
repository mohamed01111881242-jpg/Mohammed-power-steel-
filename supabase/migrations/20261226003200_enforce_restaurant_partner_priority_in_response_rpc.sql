-- Enforce restaurant delivery partner priority inside the authoritative response RPC.
-- This is a canonical migration for the isolated/dev branch; do not apply to production
-- until the full migration chain and release approval are complete.
CREATE OR REPLACE FUNCTION public.respond_external_delivery_request(
 p_delivery_request_id uuid,
 p_organization_id uuid,
 p_accept boolean,
 p_response_notes text DEFAULT NULL::text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
 v_dispatch public.restaurant_external_delivery_dispatch%rowtype;
 v_quote public.delivery_route_quotes%rowtype;
 v_offer_id uuid;
 v_user uuid := (select auth.uid());
 v_fallback jsonb;
BEGIN
 IF v_user IS NULL
  OR NOT private.has_org_role(p_organization_id,array['owner','admin','manager'])
  OR NOT EXISTS(
   SELECT 1 FROM public.organizations
   WHERE id=p_organization_id AND account_type='delivery_company'
  ) THEN
  RAISE EXCEPTION 'Delivery company manager access required' USING errcode='42501';
 END IF;

 -- Serialize every response for this delivery before examining or changing its queue.
 PERFORM 1 FROM public.service_requests
 WHERE id=p_delivery_request_id AND request_type='delivery'
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Delivery request not found'; END IF;

 -- Lock the complete partner queue in deterministic order. The parent request lock
 -- above is the serialization point shared by every company response.
 PERFORM 1
 FROM public.restaurant_external_delivery_dispatch q
 WHERE q.delivery_request_id=p_delivery_request_id
 ORDER BY q.partner_priority,q.created_at,q.id
 FOR UPDATE;

 SELECT * INTO v_dispatch
 FROM public.restaurant_external_delivery_dispatch
 WHERE delivery_request_id=p_delivery_request_id
  AND delivery_organization_id=p_organization_id
 FOR UPDATE;
 IF v_dispatch.id IS NULL THEN
  RAISE EXCEPTION 'This restaurant has not assigned the request to your company';
 END IF;
 IF v_dispatch.status<>'pending' THEN
  RETURN jsonb_build_object('state',v_dispatch.status,'offer_id',v_dispatch.offer_id);
 END IF;

 IF EXISTS(
  SELECT 1 FROM public.restaurant_external_delivery_dispatch accepted
  WHERE accepted.delivery_request_id=p_delivery_request_id AND accepted.status='accepted'
 ) THEN
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='cancelled',updated_at=now()
  WHERE id=v_dispatch.id AND status='pending';
  RETURN jsonb_build_object('state','already_accepted_by_another_company');
 END IF;

 IF NOT p_accept THEN
  UPDATE public.restaurant_external_delivery_dispatch
  SET status='rejected',responded_by=v_user,responded_at=now(),
   response_notes=nullif(left(trim(coalesce(p_response_notes,'')),1000),''),
   updated_at=now()
  WHERE id=v_dispatch.id;
  -- Rejection advances the queue; the dispatcher itself respects remaining partners.
  v_fallback:=private.dispatch_ready_restaurant_food_order(p_delivery_request_id);
  RETURN jsonb_build_object('state','rejected','fallback',v_fallback);
 END IF;

 -- A later partner cannot bypass the queue by calling this RPC directly.
 -- Only earlier pending partners that cover the pickup and (for intercity) dropoff
 -- block this company; an earlier company without coverage does not block the turn.
 IF EXISTS(
  SELECT 1
  FROM public.restaurant_external_delivery_dispatch earlier
  JOIN public.service_requests delivery
   ON delivery.id=earlier.delivery_request_id
  LEFT JOIN public.delivery_route_details route
   ON route.delivery_request_id=earlier.delivery_request_id
  WHERE earlier.delivery_request_id=p_delivery_request_id
   AND earlier.status='pending'
   AND (
    earlier.partner_priority<v_dispatch.partner_priority
    OR (
     earlier.partner_priority=v_dispatch.partner_priority
     AND (earlier.created_at,earlier.id)<(v_dispatch.created_at,v_dispatch.id)
    )
   )
   AND EXISTS(
    SELECT 1 FROM public.delivery_coverage_areas origin_area
    WHERE origin_area.organization_id=earlier.delivery_organization_id
     AND origin_area.is_active
     AND lower(trim(origin_area.city))=lower(trim(delivery.city))
   )
   AND (
    coalesce(route.trip_type,'')<>'intercity'
    OR EXISTS(
     SELECT 1 FROM public.delivery_coverage_areas destination_area
     WHERE destination_area.organization_id=earlier.delivery_organization_id
      AND destination_area.is_active
      AND lower(trim(destination_area.city))=lower(trim(route.dropoff_city))
    )
   )
 ) THEN
  RETURN jsonb_build_object('state','waiting_turn','priority',v_dispatch.partner_priority);
 END IF;

 -- Preserve the existing free-Maaref-courier-first rule.
 v_fallback:=private.dispatch_ready_restaurant_food_order(p_delivery_request_id);
 IF v_fallback->>'state' IN (
  'offered','waiting','platform_assignment_active','company_assignment_active','company_partner_lane'
 ) THEN
  RETURN jsonb_build_object('state','free_courier_priority','dispatch',v_fallback);
 END IF;

 SELECT * INTO v_quote
 FROM public.delivery_route_quotes
 WHERE delivery_request_id=p_delivery_request_id
  AND organization_id=p_organization_id
  AND quote_expires_at>now()
 ORDER BY quote_created_at DESC
 LIMIT 1;
 IF v_quote.id IS NULL THEN
  RAISE EXCEPTION 'Calculate a valid company route quote before accepting this delivery';
 END IF;

 INSERT INTO public.offers(
  request_id,provider_organization_id,created_by,price,details,status,delivery_route_quote_id
 )
 VALUES(
  p_delivery_request_id,p_organization_id,v_user,v_quote.delivery_fee_egp,
  'قبول شركة التوصيل لطلب خارجي من المطعم. '||
   coalesce(nullif(left(trim(coalesce(p_response_notes,'')),800),''),''),
  'accepted',v_quote.id
 ) RETURNING id INTO v_offer_id;

 UPDATE public.restaurant_external_delivery_dispatch
 SET status='accepted',offer_id=v_offer_id,responded_by=v_user,responded_at=now(),
  response_notes=nullif(left(trim(coalesce(p_response_notes,'')),1000),''),
  updated_at=now()
 WHERE id=v_dispatch.id;

 UPDATE public.restaurant_external_delivery_dispatch
 SET status='cancelled',updated_at=now()
 WHERE delivery_request_id=p_delivery_request_id
  AND id<>v_dispatch.id AND status='pending';

 RETURN jsonb_build_object(
  'state','accepted','offer_id',v_offer_id,
  'delivery_fee_egp',v_quote.delivery_fee_egp
 );
END;
$function$;
