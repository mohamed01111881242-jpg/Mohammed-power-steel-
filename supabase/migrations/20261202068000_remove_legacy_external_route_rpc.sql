-- Remove the superseded two-step route RPC; external requests now persist route data atomically.
drop function if exists public.save_external_delivery_route_details(uuid,text);