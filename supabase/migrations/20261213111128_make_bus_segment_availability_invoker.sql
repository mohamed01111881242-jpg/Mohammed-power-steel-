-- Keep the public wrapper as SECURITY INVOKER. Its narrowly scoped private
-- helper remains SECURITY DEFINER to calculate occupancy across booking rows
-- protected by customer/driver RLS.
REVOKE EXECUTE ON FUNCTION private.bus_segment_available_seats(uuid,integer,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.bus_segment_available_seats(uuid,integer,integer) TO authenticated;
ALTER FUNCTION public.bus_route_segment_availability(uuid,uuid,uuid) SECURITY INVOKER;
