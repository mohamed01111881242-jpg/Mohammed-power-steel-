-- Enable realtime for marketplace tables that exist at this point in the migration chain.
alter publication supabase_realtime add table public.offers, public.service_requests;
