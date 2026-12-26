-- Keep the city required by restaurant food-order handoff persistence.
-- Older delivery handoff rows remain valid; the new field is nullable for
-- backwards compatibility and is populated by save_food_order_handoff.
alter table public.delivery_handoff_details
  add column if not exists dropoff_city text;

comment on column public.delivery_handoff_details.dropoff_city is
  'Customer-provided destination city for food-order delivery handoff.';
