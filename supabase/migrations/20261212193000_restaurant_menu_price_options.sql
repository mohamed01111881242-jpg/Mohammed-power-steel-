-- Add transparent meal-size/portion price choices while retaining legacy single-price rows.
alter table public.restaurant_menu_items add column if not exists price_options jsonb not null default '[]'::jsonb;
alter table public.restaurant_menu_items drop constraint if exists restaurant_menu_items_price_options_array_check;
alter table public.restaurant_menu_items add constraint restaurant_menu_items_price_options_array_check check (jsonb_typeof(price_options) = 'array');
