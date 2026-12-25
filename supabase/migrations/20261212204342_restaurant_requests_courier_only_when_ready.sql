-- Food orders are restaurant orders, not courier dispatch requests.
-- The restaurant creates a separate external-delivery request only after preparation.
-- Keep the legacy trigger installed for compatibility, but prevent it from publishing
-- an automatic delivery request at customer checkout.
create or replace function private.create_delivery_request_for_food_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  return new;
end;
$function$;