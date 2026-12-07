#!/usr/bin/env python3
"""Static contract for restaurant pickup -> food-order delivery route integration."""
from pathlib import Path

migration = Path("supabase/migrations/20261207110000_restaurant_pickup_location_for_food_orders.sql").read_text(encoding="utf-8")
business_ui = Path("business-tools.html").read_text(encoding="utf-8")
customer_ui = Path("customer.html").read_text(encoding="utf-8")
quote_fn = Path("supabase/functions/delivery-route-quote/index.ts").read_text(encoding="utf-8")

required_migration = [
    "create table if not exists public.restaurant_pickup_locations",
    "public.get_restaurant_pickup_location",
    "public.save_restaurant_pickup_location",
    "private.sync_open_food_order_delivery_routes",
    "create trigger sync_open_food_order_delivery_routes",
    "create or replace function public.save_delivery_handoff",
    "if v_request_type='food_order' then",
    "insert into public.delivery_route_details",
    "join public.delivery_handoff_details h on h.request_id=parent.id",
]
missing = [item for item in required_migration if item not in migration]
if missing:
    raise SystemExit("Restaurant food delivery migration contract missing: " + "; ".join(missing))

required_ui = [
    'id="restaurantPickupAddress"',
    'id="restaurantPickupLat"',
    'id="restaurantPickupLng"',
    "get_restaurant_pickup_location",
    "save_restaurant_pickup_location",
]
missing = [item for item in required_ui if item not in business_ui]
if missing:
    raise SystemExit("Restaurant pickup settings UI missing: " + "; ".join(missing))

if "save_delivery_handoff" not in customer_ui or "kind==='delivery'" not in customer_ui:
    raise SystemExit("Customer food-order handoff flow contract missing")
if '.from("delivery_route_details")' not in quote_fn:
    raise SystemExit("Delivery quote function no longer reads route details")

print("Restaurant food delivery route contract OK: branch pickup location can populate linked food-order delivery routes.")
