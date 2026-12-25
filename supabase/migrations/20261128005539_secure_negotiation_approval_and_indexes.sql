
revoke all on function public.approve_negotiated_agreement(uuid) from public;
revoke all on function public.approve_negotiated_agreement(uuid) from anon;
grant execute on function public.approve_negotiated_agreement(uuid) to authenticated;
create index if not exists negotiation_sessions_request_idx on public.negotiation_sessions(request_id);
create index if not exists negotiation_messages_sender_idx on public.negotiation_messages(sender_user_id);
create index if not exists negotiation_private_terms_org_idx on public.negotiation_private_terms(organization_id);
create index if not exists negotiation_private_terms_creator_idx on public.negotiation_private_terms(created_by);
