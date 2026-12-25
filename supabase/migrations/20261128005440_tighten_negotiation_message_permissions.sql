
drop policy if exists negotiation_messages_participant_insert on public.negotiation_messages;
create policy negotiation_messages_participant_insert on public.negotiation_messages
for insert to authenticated
with check (
  sender_user_id = (select auth.uid())
  and (
    (sender_type = 'customer'
      and audience in ('both','customer_only')
      and exists (
        select 1 from public.negotiation_sessions s
        where s.id = negotiation_messages.session_id and private.is_org_member(s.customer_organization_id)
      ))
    or
    (sender_type = 'provider'
      and audience in ('both','provider_only')
      and exists (
        select 1 from public.negotiation_sessions s
        where s.id = negotiation_messages.session_id and private.is_org_member(s.provider_organization_id)
      ))
  )
);
drop policy if exists negotiation_private_terms_own_org on public.negotiation_private_terms;
create policy negotiation_private_terms_own_org on public.negotiation_private_terms
for all to authenticated
using (private.is_org_member(organization_id) and created_by = (select auth.uid()))
with check (private.is_org_member(organization_id) and created_by = (select auth.uid()));
