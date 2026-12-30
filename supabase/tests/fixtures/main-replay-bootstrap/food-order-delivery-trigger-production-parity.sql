-- Disposable replay compatibility fixture.
-- Production read-only inspection on 2026-12-26 confirmed this exact trigger
-- implementation: food-order insertion does not create the delivery child.
-- The restaurant-ready lifecycle is responsible for later delivery creation.
-- This fixture aligns main-branch replay with the currently hosted definition;
-- it is never applied to the hosted database.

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
