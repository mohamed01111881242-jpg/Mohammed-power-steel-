-- Require the canonical platform-owner predicate for the administrative
-- temporary-courier bookings read endpoint. The previous JWT-email-only
-- check could authorize an account whose UID was not registered in
-- public.platform_admins.
CREATE OR REPLACE FUNCTION public.admin_list_temp_courier_bookings()
RETURNS TABLE(
  booking_id uuid,
  title text,
  city text,
  area text,
  status text,
  starts_at timestamptz,
  ends_at timestamptz,
  requester_kind text,
  requester_user_id uuid,
  selected_courier_user_id uuid,
  accepted_amount_egp numeric,
  applications_count bigint,
  open_incidents bigint
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_platform_admin() THEN
    RAISE EXCEPTION 'غير مصرح: إدارة المنصة فقط'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    b.id,
    b.title,
    b.city,
    b.area,
    b.status,
    b.starts_at,
    b.ends_at,
    b.requester_kind,
    b.requester_user_id,
    b.selected_courier_user_id,
    b.accepted_amount_egp,
    (SELECT count(*) FROM public.maaref_temp_courier_applications a
      WHERE a.booking_id = b.id),
    (SELECT count(*) FROM public.maaref_temp_courier_incidents i
      WHERE i.booking_id = b.id AND i.status IN ('open', 'under_review'))
  FROM public.maaref_temp_courier_bookings b
  ORDER BY b.created_at DESC
  LIMIT 500;
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_list_temp_courier_bookings()
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_temp_courier_bookings()
  TO authenticated;
