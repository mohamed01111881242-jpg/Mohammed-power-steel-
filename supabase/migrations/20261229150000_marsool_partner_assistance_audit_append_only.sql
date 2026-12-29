-- Enforce append-only semantics for the Marsool partner-assistance audit stream.
-- Trusted lifecycle RPCs may INSERT events; UPDATE/DELETE are rejected at the database layer.

create or replace function private.reject_marsool_assistance_event_mutation()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  raise exception 'Marsool partner-assistance audit events are append-only'
    using errcode = '42501';
end;
$function$;

revoke all on function private.reject_marsool_assistance_event_mutation() from public, anon, authenticated;

drop trigger if exists marsool_partner_assistance_events_append_only
  on public.marsool_partner_assistance_events;

create trigger marsool_partner_assistance_events_append_only
before update or delete on public.marsool_partner_assistance_events
for each row
execute function private.reject_marsool_assistance_event_mutation();

comment on function private.reject_marsool_assistance_event_mutation() is
  'Rejects UPDATE and DELETE on the Marsool partner-assistance audit stream.';
