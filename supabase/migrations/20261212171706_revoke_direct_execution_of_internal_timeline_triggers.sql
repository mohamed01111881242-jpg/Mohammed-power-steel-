-- Trigger-only SECURITY DEFINER functions must not be callable through the Data API.
alter function public.capture_service_request_timeline() set search_path = '';
revoke all on function public.capture_service_request_timeline() from public, anon, authenticated;
revoke all on function public.enqueue_restaurant_delivery_companies_for_route() from public, anon, authenticated;
