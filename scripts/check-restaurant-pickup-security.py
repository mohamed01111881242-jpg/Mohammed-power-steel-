from pathlib import Path

pickup = Path("supabase/migrations/20261207110000_restaurant_pickup_location_for_food_orders.sql").read_text()
owner = Path("supabase/migrations/20261207120000_expose_platform_owner_check_for_ai_workforce.sql").read_text()
business_tools = Path("business-tools.html").read_text()

checks = {
    "pickup table enables RLS": "alter table public.restaurant_pickup_locations enable row level security" in pickup,
    "pickup table denies direct client table access": "revoke all on public.restaurant_pickup_locations from public,anon,authenticated" in pickup,
    "pickup read requires restaurant membership": "private.is_org_member(p_restaurant_organization_id)" in pickup,
    "pickup write requires restaurant manager role": "private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])" in pickup,
    "pickup coordinates are range checked": "p_pickup_latitude not between -90 and 90" in pickup and "p_pickup_longitude not between -180 and 180" in pickup,
    "handoff requires authenticated requester": "if v_user is null" in pickup,
    "handoff requires request creator": "v_request_created_by is distinct from v_user" in pickup,
    "handoff coordinates are range checked": "p_dropoff_latitude not between -90 and 90" in pickup and "p_dropoff_longitude not between -180 and 180" in pickup,
    "pickup RPCs revoke public and anon": "revoke all on function public.get_restaurant_pickup_location(uuid) from public,anon" in pickup and "revoke all on function public.save_restaurant_pickup_location(uuid,text,double precision,double precision) from public,anon" in pickup,
    "pickup RPCs grant authenticated": "grant execute on function public.get_restaurant_pickup_location(uuid) to authenticated" in pickup and "grant execute on function public.save_restaurant_pickup_location(uuid,text,double precision,double precision) to authenticated" in pickup,
    "restaurant pickup frontend detects unavailable production RPC": "restaurantPickupFeatureAvailable=false" in business_tools and "PGRST202" in business_tools,
    "restaurant pickup frontend disables unsupported controls": "el.disabled=true" in business_tools and "ميزة موقع استلام المطعم غير مفعّلة" in business_tools,
    "restaurant pickup save action is guarded when feature is unavailable": "||!restaurantPickupFeatureAvailable)return" in business_tools,
    "owner check delegates to protected private helper": "select private.is_platform_admin()" in owner,
    "owner check revokes anon and grants authenticated": "revoke all on function public.is_platform_owner() from public, anon" in owner and "grant execute on function public.is_platform_owner() to authenticated" in owner,
}

for name, passed in checks.items():
    print(f"{'PASS' if passed else 'FAIL'}: {name}")
if not all(checks.values()):
    raise SystemExit(1)
print(f"Restaurant pickup and owner RPC contracts OK: {len(checks)} checks.")
