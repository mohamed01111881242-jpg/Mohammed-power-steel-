-- Add the destination snapshot columns already consumed by route-segment booking RPCs.
-- Existing bookings/waitlist entries remain valid; historical destination coordinates stay NULL.

alter table public.bus_bookings
  add column if not exists dropoff_lat double precision
    check (dropoff_lat between -90 and 90),
  add column if not exists dropoff_lng double precision
    check (dropoff_lng between -180 and 180),
  add column if not exists dropoff_label text not null default 'موقع النزول غير محدد';

alter table public.bus_waitlist
  add column if not exists dropoff_lat double precision
    check (dropoff_lat between -90 and 90),
  add column if not exists dropoff_lng double precision
    check (dropoff_lng between -180 and 180),
  add column if not exists dropoff_label text not null default 'موقع النزول غير محدد';

comment on column public.bus_bookings.dropoff_lat is
  'Destination latitude snapshot for route-segment bus bookings; NULL for legacy bookings without a saved destination.';
comment on column public.bus_bookings.dropoff_lng is
  'Destination longitude snapshot for route-segment bus bookings; NULL for legacy bookings without a saved destination.';
comment on column public.bus_bookings.dropoff_label is
  'Human-readable destination stop snapshot for route-segment bus bookings.';
comment on column public.bus_waitlist.dropoff_lat is
  'Destination latitude snapshot for route-segment bus waitlist entries.';
comment on column public.bus_waitlist.dropoff_lng is
  'Destination longitude snapshot for route-segment bus waitlist entries.';
comment on column public.bus_waitlist.dropoff_label is
  'Human-readable destination stop snapshot for route-segment bus waitlist entries.';
