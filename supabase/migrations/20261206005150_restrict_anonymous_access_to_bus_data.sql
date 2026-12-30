revoke all on table public.bus_driver_profiles,public.bus_trips,public.bus_bookings from anon,public;
grant select on table public.bus_driver_profiles,public.bus_trips,public.bus_bookings to authenticated;
revoke insert,update,delete on table public.bus_driver_profiles,public.bus_trips,public.bus_bookings from authenticated;