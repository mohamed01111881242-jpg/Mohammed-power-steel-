-- Serialize every company response on the delivery parent row before
-- touching a partner dispatch row. This establishes one global lock order:
-- service_requests parent -> restaurant_external_delivery_dispatch child.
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
  v_result jsonb;
BEGIN
  -- Authorize the company manager before reading dispatch state or exposing SLA details.
  IF (SELECT auth.uid()) IS NULL
     OR NOT private.has_org_role(p_organization_id,ARRAY['owner','admin','manager'])
     OR NOT EXISTS (
       SELECT 1 FROM public.organizations
       WHERE id=p_organization_id AND account_type='delivery_company'
     ) THEN
    RAISE EXCEPTION 'Delivery company manager access required' USING errcode='42501';
  END IF;

  -- Acquire the parent lock first. Without this, two simultaneous responses
  -- can lock different child rows and then deadlock while the preserved
  -- implementation attempts to lock the same parent row.
  PERFORM 1
  FROM public.service_requests r
  WHERE r.id=p_delivery_request_id
    AND r.request_type='delivery'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery request not found';
  END IF;

  -- The SLA refresher uses the same parent lock; it is re-entrant in this
  -- transaction and cannot invert the parent/child lock order.
  PERFORM private.refresh_restaurant_delivery_partner_sla(p_delivery_request_id);

  SELECT * INTO v_dispatch
  FROM public.restaurant_external_delivery_dispatch d
  WHERE d.delivery_request_id=p_delivery_request_id
    AND d.delivery_organization_id=p_organization_id
  FOR UPDATE;

  IF v_dispatch.id IS NULL THEN
    RAISE EXCEPTION 'This restaurant has not assigned the request to your company';
  END IF;

  IF v_dispatch.status='expired' THEN
    RETURN jsonb_build_object('state','expired','response_deadline_at',v_dispatch.response_deadline_at);
  END IF;

  IF v_dispatch.status='pending' AND (
    v_dispatch.turn_started_at IS NULL
    OR v_dispatch.response_deadline_at IS NULL
    OR v_dispatch.response_deadline_at<=now()
  ) THEN
    RETURN jsonb_build_object('state','waiting_turn','response_deadline_at',v_dispatch.response_deadline_at);
  END IF;

  v_result:=private.respond_external_delivery_request_without_sla(
    p_delivery_request_id,p_organization_id,p_accept,p_response_notes
  );

  IF NOT p_accept THEN
    PERFORM private.refresh_restaurant_delivery_partner_sla(p_delivery_request_id);
  END IF;

  RETURN v_result;
END;
$function$;

REVOKE ALL ON FUNCTION public.respond_external_delivery_request(uuid,uuid,boolean,text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_external_delivery_request(uuid,uuid,boolean,text)
  TO authenticated;
