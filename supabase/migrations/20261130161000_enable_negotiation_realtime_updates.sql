-- Enable realtime for negotiation tables only after their foundation migration creates them.
alter publication supabase_realtime add table public.negotiation_messages, public.deal_agreements;
