-- Defense in depth: location history is only accessed through privileged admin RPCs.
-- No direct client policies are added; service_role and the table owner retain required access.
alter table public.admin_courier_location_history enable row level security;
