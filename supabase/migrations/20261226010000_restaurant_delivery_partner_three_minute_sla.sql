-- Three-minute response window for the currently active restaurant delivery partner.
-- The clock starts only when a partner reaches the head of the eligible queue and
-- no Maaref platform-courier assignment is active. Development branch only.
ALTER TABLE public.restaurant_external_delivery_dispatch
  ADD COLUMN IF NOT EXISTS turn_started_at timestamptz,
  ADD COLUMN IF NOT EXISTS response_deadline_at timestamptz;

ALTER TABLE public.restaurant_external_delivery_dispatch
  DROP CONSTRAINT IF EXISTS restaurant_external_delivery_dispatch_status_check;
ALTER TABLE public.restaurant_external_delivery_dispatch
  ADD CONSTRAINT restaurant_external_delivery_dispatch_status_check
  CHECK (status IN ('pending','accepted','rejected','cancelled','expired'));

CREATE INDEX IF NOT EXISTS restaurant_external_dispatch_active_deadline_idx
  ON public.restaurant_external_delivery_dispatch(response_deadline_at)
  WHERE status='pending' AND response_deadline_at IS NOT NULL;

CREATE OR REPLACE FUNCTION private.refresh_restaurant_delivery_partner_sla(
  p_delivery_request_id uuid DEFAULT NULL
) RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_request record;
  v_head_id uuid;
  v_count integer := 0;
BEGIN
  -- A cancelled/completed parent request is terminal: retire every still-pending
  -- company dispatch so stale active clocks cannot remain actionable in inboxes.
  UPDATE public.restaurant_external_delivery_dispatch d
  SET status='cancelled',
      turn_started_at=NULL,
      response_deadline_at=NULL,
      updated_at=now()
  WHERE d.status='pending'
    AND EXISTS (
      SELECT 1
      FROM public.service_requests r
      WHERE r.id=d.delivery_request_id
        AND r.status IN ('cancelled','completed')
    );

  FOR v_request IN
    SELECT r.id, r.city
    FROM public.service_requests r
    WHERE r.request_type='delivery'
      AND r.title LIKE 'طلب توصيل خارجي:%'
      AND r.status NOT IN ('cancelled','completed')
      AND (p_delivery_request_id IS NULL OR r.id=p_delivery_request_id)
      -- Only fetch requests that can advance now. This prevents old requests
      -- without a live eligible partner turn from occupying the first 500 rows.
      AND NOT EXISTS (
        SELECT 1
        FROM public.restaurant_external_delivery_dispatch accepted
        WHERE accepted.delivery_request_id=r.id
          AND accepted.status='accepted'
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.delivery_courier_assignments courier
        WHERE courier.delivery_request_id=r.id
          AND courier.status IN ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.platform_delivery_assignments platform
        WHERE platform.delivery_request_id=r.id
          AND platform.status IN ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')
      )
      AND EXISTS (
        SELECT 1
        FROM public.restaurant_external_delivery_dispatch candidate
        LEFT JOIN public.delivery_route_details candidate_route
          ON candidate_route.delivery_request_id=candidate.delivery_request_id
        WHERE candidate.delivery_request_id=r.id
          AND candidate.status='pending'
          AND (candidate.response_deadline_at IS NULL OR candidate.response_deadline_at<=now())
          -- Candidate must cover both ends when the route is intercity.
          AND EXISTS (
            SELECT 1 FROM public.delivery_coverage_areas candidate_origin
            WHERE candidate_origin.organization_id=candidate.delivery_organization_id
              AND candidate_origin.is_active
              AND lower(trim(candidate_origin.city))=lower(trim(r.city))
          )
          AND (
            coalesce(candidate_route.trip_type,'')<>'intercity'
            OR EXISTS (
              SELECT 1 FROM public.delivery_coverage_areas candidate_destination
              WHERE candidate_destination.organization_id=candidate.delivery_organization_id
                AND candidate_destination.is_active
                AND lower(trim(candidate_destination.city))=lower(trim(candidate_route.dropoff_city))
            )
          )
          -- Only the first eligible partner may own or start the timer.
          AND NOT EXISTS (
            SELECT 1
            FROM public.restaurant_external_delivery_dispatch earlier
            LEFT JOIN public.delivery_route_details earlier_route
              ON earlier_route.delivery_request_id=earlier.delivery_request_id
            WHERE earlier.delivery_request_id=r.id
              AND earlier.status='pending'
              AND (earlier.partner_priority<candidate.partner_priority
                OR (earlier.partner_priority=candidate.partner_priority
                  AND (earlier.created_at,earlier.id)<(candidate.created_at,candidate.id)))
              AND EXISTS (
                SELECT 1 FROM public.delivery_coverage_areas earlier_origin
                WHERE earlier_origin.organization_id=earlier.delivery_organization_id
                  AND earlier_origin.is_active
                  AND lower(trim(earlier_origin.city))=lower(trim(r.city))
              )
              AND (
                coalesce(earlier_route.trip_type,'')<>'intercity'
                OR EXISTS (
                  SELECT 1 FROM public.delivery_coverage_areas earlier_destination
                  WHERE earlier_destination.organization_id=earlier.delivery_organization_id
                    AND earlier_destination.is_active
                    AND lower(trim(earlier_destination.city))=lower(trim(earlier_route.dropoff_city))
                )
              )
          )
      )
    ORDER BY r.created_at
    LIMIT 500
  LOOP
    -- This parent-row lock serializes SLA advancement with company responses.
    PERFORM 1
    FROM public.service_requests r
    WHERE r.id=v_request.id
    FOR UPDATE SKIP LOCKED;
    IF NOT FOUND THEN
      CONTINUE;
    END IF;

    -- Only an offer whose own active turn expired is expired. Waiting partners
    -- have no clock until they become the first eligible company.
    UPDATE public.restaurant_external_delivery_dispatch d
    SET status='expired', updated_at=now()
    WHERE d.delivery_request_id=v_request.id
      AND d.status='pending'
      AND d.response_deadline_at IS NOT NULL
      AND d.response_deadline_at<=now();
    IF FOUND THEN
      v_count:=v_count+1;
    END IF;

    -- Preserve Maaref's free-courier-first rule: do not start a company timer
    -- while a platform courier assignment is still active.
    IF EXISTS (
      SELECT 1 FROM public.delivery_courier_assignments a
      WHERE a.delivery_request_id=v_request.id
        AND a.status IN ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')
    ) OR EXISTS (
      SELECT 1 FROM public.platform_delivery_assignments a
      WHERE a.delivery_request_id=v_request.id
        AND a.status IN ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')
    ) THEN
      CONTINUE;
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.restaurant_external_delivery_dispatch d
      WHERE d.delivery_request_id=v_request.id AND d.status='accepted'
    ) THEN
      CONTINUE;
    END IF;

    -- Find the first still-pending partner that covers both ends of an
    -- intercity route. An earlier company without full coverage cannot block.
    SELECT d.id INTO v_head_id
    FROM public.restaurant_external_delivery_dispatch d
    LEFT JOIN public.delivery_route_details route
      ON route.delivery_request_id=d.delivery_request_id
    WHERE d.delivery_request_id=v_request.id
      AND d.status='pending'
      AND EXISTS (
        SELECT 1 FROM public.delivery_coverage_areas origin_area
        WHERE origin_area.organization_id=d.delivery_organization_id
          AND origin_area.is_active
          AND lower(trim(origin_area.city))=lower(trim(v_request.city))
      )
      AND (
        coalesce(route.trip_type,'')<>'intercity'
        OR EXISTS (
          SELECT 1 FROM public.delivery_coverage_areas destination_area
          WHERE destination_area.organization_id=d.delivery_organization_id
            AND destination_area.is_active
            AND lower(trim(destination_area.city))=lower(trim(route.dropoff_city))
        )
      )
    ORDER BY d.partner_priority,d.created_at,d.id
    LIMIT 1;

    IF v_head_id IS NOT NULL THEN
      UPDATE public.restaurant_external_delivery_dispatch
      SET turn_started_at=coalesce(turn_started_at,now()),
          response_deadline_at=coalesce(response_deadline_at,now()+interval '3 minutes'),
          updated_at=CASE WHEN turn_started_at IS NULL THEN now() ELSE updated_at END
      WHERE id=v_head_id AND status='pending'
        AND (response_deadline_at IS NULL OR response_deadline_at>now());
    END IF;
  END LOOP;

  RETURN v_count;
END;
$function$;

REVOKE ALL ON FUNCTION private.refresh_restaurant_delivery_partner_sla(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.refresh_restaurant_delivery_partner_sla(uuid)
  TO service_role;

-- Keep the existing implementation intact behind a private name. The public
-- RPC below adds the authoritative time-window check around that implementation.
ALTER FUNCTION public.respond_external_delivery_request(uuid,uuid,boolean,text)
  SET SCHEMA private;
ALTER FUNCTION private.respond_external_delivery_request(uuid,uuid,boolean,text)
  RENAME TO respond_external_delivery_request_without_sla;

REVOKE ALL ON FUNCTION private.respond_external_delivery_request_without_sla(uuid,uuid,boolean,text)
  FROM PUBLIC, anon, authenticated;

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

  -- A rejection immediately activates the next eligible partner's clock.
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

-- Expose the active turn and its deadline to delivery-company dashboards without
-- changing the existing RPC's return signature.
CREATE OR REPLACE FUNCTION public.list_external_delivery_partner_requests_sla(
  p_organization_id uuid
) RETURNS TABLE(
  delivery_request_id uuid,
  dispatch_id uuid,
  restaurant_organization_id uuid,
  restaurant_name text,
  request_title text,
  request_city text,
  request_details text,
  pickup_address text,
  pickup_latitude double precision,
  pickup_longitude double precision,
  dropoff_address text,
  dropoff_latitude double precision,
  dropoff_longitude double precision,
  ready_at timestamptz,
  partner_priority integer,
  created_at timestamptz,
  turn_started_at timestamptz,
  response_deadline_at timestamptz,
  seconds_remaining integer
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.has_org_role(p_organization_id,ARRAY['owner','admin','manager'])
     OR NOT EXISTS (
       SELECT 1 FROM public.organizations
       WHERE id=p_organization_id AND account_type='delivery_company'
     ) THEN
    RAISE EXCEPTION 'Delivery company manager access required' USING errcode='42501';
  END IF;

  RETURN QUERY
  SELECT d.delivery_request_id,d.id,d.restaurant_organization_id,rorg.name,
    r.title,r.city,r.details,
    CASE WHEN d.turn_started_at IS NOT NULL AND d.response_deadline_at>now() THEN pl.pickup_address END,
    CASE WHEN d.turn_started_at IS NOT NULL AND d.response_deadline_at>now() THEN pl.pickup_latitude END,
    CASE WHEN d.turn_started_at IS NOT NULL AND d.response_deadline_at>now() THEN pl.pickup_longitude END,
    CASE WHEN d.turn_started_at IS NOT NULL AND d.response_deadline_at>now() THEN h.dropoff_address END,
    CASE WHEN d.turn_started_at IS NOT NULL AND d.response_deadline_at>now() THEN h.dropoff_latitude END,
    CASE WHEN d.turn_started_at IS NOT NULL AND d.response_deadline_at>now() THEN h.dropoff_longitude END,
    pl.ready_at,
    d.partner_priority,d.created_at,d.turn_started_at,d.response_deadline_at,
    CASE WHEN d.response_deadline_at IS NULL THEN NULL
      ELSE greatest(0,ceil(extract(epoch FROM (d.response_deadline_at-now())))::integer)
    END
  FROM public.restaurant_external_delivery_dispatch d
  JOIN public.service_requests r ON r.id=d.delivery_request_id
    AND r.status NOT IN ('cancelled','completed')
  JOIN public.organizations rorg ON rorg.id=d.restaurant_organization_id
  JOIN public.delivery_request_pickup_locations pl ON pl.delivery_request_id=d.delivery_request_id
  JOIN public.delivery_handoff_details h ON h.request_id=d.delivery_request_id
  WHERE d.delivery_organization_id=p_organization_id
    AND d.status='pending'
    AND EXISTS (
      SELECT 1 FROM public.delivery_coverage_areas own_origin
      WHERE own_origin.organization_id=d.delivery_organization_id
        AND own_origin.is_active
        AND lower(trim(own_origin.city))=lower(trim(r.city))
    )
    AND (
      coalesce((SELECT route.trip_type FROM public.delivery_route_details route
        WHERE route.delivery_request_id=d.delivery_request_id LIMIT 1),'')<>'intercity'
      OR EXISTS (
        SELECT 1 FROM public.delivery_coverage_areas own_destination
        JOIN public.delivery_route_details own_route
          ON own_route.delivery_request_id=d.delivery_request_id
        WHERE own_destination.organization_id=d.delivery_organization_id
          AND own_destination.is_active
          AND lower(trim(own_destination.city))=lower(trim(own_route.dropoff_city))
      )
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.restaurant_external_delivery_dispatch accepted
      WHERE accepted.delivery_request_id=d.delivery_request_id AND accepted.status='accepted'
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.restaurant_external_delivery_dispatch earlier
      LEFT JOIN public.delivery_route_details route
        ON route.delivery_request_id=earlier.delivery_request_id
      WHERE earlier.delivery_request_id=d.delivery_request_id
        AND earlier.status='pending'
        AND (earlier.partner_priority<d.partner_priority
          OR (earlier.partner_priority=d.partner_priority
            AND (earlier.created_at,earlier.id)<(d.created_at,d.id)))
        AND EXISTS (
          SELECT 1 FROM public.delivery_coverage_areas origin_area
          WHERE origin_area.organization_id=earlier.delivery_organization_id
            AND origin_area.is_active
            AND lower(trim(origin_area.city))=lower(trim(r.city))
        )
        AND (
          coalesce(route.trip_type,'')<>'intercity'
          OR EXISTS (
            SELECT 1 FROM public.delivery_coverage_areas destination_area
            WHERE destination_area.organization_id=earlier.delivery_organization_id
              AND destination_area.is_active
              AND lower(trim(destination_area.city))=lower(trim(route.dropoff_city))
          )
        )
    )
  ORDER BY d.partner_priority,d.created_at,d.id
  LIMIT 100;
END;
$function$;

REVOKE ALL ON FUNCTION public.list_external_delivery_partner_requests_sla(uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_external_delivery_partner_requests_sla(uuid)
  TO authenticated;

-- Run the SLA advancement independently of the existing courier timeout worker.
DO $schedule$
DECLARE
  v_job_id bigint;
BEGIN
  SELECT jobid INTO v_job_id FROM cron.job
  WHERE jobname='maaref-restaurant-partner-three-minute-sla';
  IF v_job_id IS NOT NULL THEN
    PERFORM cron.unschedule(v_job_id);
  END IF;
  PERFORM cron.schedule(
    'maaref-restaurant-partner-three-minute-sla',
    '15 seconds',
    'select private.refresh_restaurant_delivery_partner_sla(null);'
  );
END
$schedule$;
