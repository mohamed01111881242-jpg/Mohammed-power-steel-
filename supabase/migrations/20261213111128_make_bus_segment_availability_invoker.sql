
-- The public wrapper only validates the requested open trip/stops.
-- Its private helper is the narrow SECURITY DEFINER boundary that calculates
-- occupancy across bookings hidden by customer/driver RLS.
REVOKE EXECUTE ON FUNCTION private.bus_segment_available_seats(uuid,integer,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.bus_segment_available_seats(uuid,integer,integer) TO authenticated;
ALTER FUNCTION public.bus_route_segment_availability(uuid,uuid,uuid) SECURITY INVOKER;
