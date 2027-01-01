-- Restaurant menu add-ons and cuisine categories.
alter table public.restaurant_menu_items
  add column if not exists addons jsonb not null default '[]'::jsonb;

alter table public.restaurant_menu_items
  drop constraint if exists restaurant_menu_items_addons_check;

alter table public.restaurant_menu_items
  add constraint restaurant_menu_items_addons_check
  check (case when jsonb_typeof(addons) = 'array' then jsonb_array_length(addons) <= 20 else false end);

comment on column public.restaurant_menu_items.addons is
  'Optional list of customer-selectable add-ons for this menu item; each entry is a short text label.';
