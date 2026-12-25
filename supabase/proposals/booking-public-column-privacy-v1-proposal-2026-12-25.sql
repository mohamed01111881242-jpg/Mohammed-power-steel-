-- PROPOSAL ONLY — DO NOT APPLY TO PRODUCTION.
-- Minimize anonymous booking catalog exposure at the column privilege layer.
-- Authenticated owner workspace retains table-level SELECT and is still constrained by RLS.
-- Anonymous customers can read only fields needed to render public venue/resource hours.
-- Sensitive JSON notes and internal creator/policy fields are intentionally excluded.

revoke select on table public.booking_providers from public,anon;
grant select (id,organization_id,activity_code,timezone,status,created_at,updated_at)
  on table public.booking_providers to anon;

revoke select on table public.booking_resources from public,anon;
grant select (id,provider_id,resource_name,resource_kind,capacity,slot_increment_minutes,is_active,created_at,updated_at)
  on table public.booking_resources to anon;

revoke select on table public.booking_resource_hours from public,anon;
grant select (id,resource_id,weekday,opens_at,closes_at,is_closed)
  on table public.booking_resource_hours to anon;

revoke select on table public.booking_resource_exceptions from public,anon;
grant select (id,resource_id,exception_date,opens_at,closes_at,is_closed)
  on table public.booking_resource_exceptions to anon;

-- Price rules are intentionally public so the customer can compare published prices.
-- Do not grant anon access to reservations or reservation events.
revoke select on table public.booking_reservations,public.booking_reservation_events from public,anon;
