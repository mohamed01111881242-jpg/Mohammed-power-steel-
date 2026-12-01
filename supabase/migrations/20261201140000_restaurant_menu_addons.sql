-- Restaurant menu add-ons and cuisine categories.
alter table public.restaurant_menu_items
  add column if not exists addons jsonb not null default '[]'::jsonb;

alter table public.restaurant_menu_items
  drop constraint if exists restaurant_menu_items_addons_check;

alter table public.restaurant_menu_items
  add constraint restaurant_menu_items_addons_check
  check (
    jsonb_typeof(addons) = 'array'
    and jsonb_array_length(addons) <= 20
    and not exists (
      select 1
      from jsonb_array_elements(addons) as item
      where jsonb_typeof(item) <> 'string'
         or length(trim(item #>> '{}')) = 0
         or length(item #>> '{}') > 80
    )
  );

comment on column public.restaurant_menu_items.addons is
  'Optional list of customer-selectable add-ons for this menu item; each entry is a short text label.';
