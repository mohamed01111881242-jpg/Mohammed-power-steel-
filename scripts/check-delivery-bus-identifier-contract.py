#!/usr/bin/env python3
"""Guard the distinct identifiers used by delivery assignments and bus bookings."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
dispatch = (root / "supabase/migrations/20261201195332_delivery_courier_dispatch.sql").read_text(encoding="utf-8")
bus_schema = (root / "supabase/migrations/20261206004829_maaref_bus_seat_booking_live_tracking.sql").read_text(encoding="utf-8")
food_link = (root / "supabase/migrations/20261201195309_link_food_orders_to_delivery_requests.sql").read_text(encoding="utf-8")
external = (root / "supabase/migrations/20261201203950_atomic_external_request_creation.sql").read_text(encoding="utf-8")
lifecycle = (root / "supabase/migrations/20261209110000_service_request_lifecycle_events.sql").read_text(encoding="utf-8")
courier = (root / "courier.html").read_text(encoding="utf-8")
bus = (root / "bus.html").read_text(encoding="utf-8")
workflow = (root / ".github/workflows/validate-platform-js.yml").read_text(encoding="utf-8")

checks = {
    "delivery request ID references service_requests": "delivery_request_id uuid not null unique references public.service_requests(id)" in dispatch,
    "delivery assignment has its own independent primary key": "id uuid primary key default gen_random_uuid()" in dispatch and "assignment_id uuid" in dispatch,
    "courier route lookup uses delivery request ID": "get_courier_delivery_route',{p_delivery_request_id:task.delivery_request_id}" in courier,
    "courier handoff lookup uses delivery request ID": "get_delivery_handoff',{p_delivery_request_id:id}" in courier,
    "courier assignment decisions use assignment ID": "respond_to_delivery_assignment',{p_assignment_id:id" in courier,
    "bus booking ID is independent": "id uuid primary key default gen_random_uuid()," in bus_schema and "trip_id uuid not null references public.bus_trips(id)" in bus_schema,
    "bus booking schema does not silently alias service request ID": "create table if not exists public.bus_bookings (" in bus_schema and "request_id uuid" not in bus_schema.split("create table if not exists public.bus_bookings (", 1)[1].split(");", 1)[0],
    "bus seat booking returns a booking ID": "'booking_id',v_booking.id" in bus_schema,
    "bus cancellation uses booking ID": "bus_cancel_booking',{p_booking_id:id}" in bus,
    "food order delivery child uses parent_request_id": "parent_request_id" in food_link and "references public.service_requests(id)" in food_link,
    "restaurant external delivery is created against a service request": "insert into public.service_requests(" in external and "returning id into v_request_id" in external,
    "request lifecycle event stream is currently service-request scoped": "request_id uuid not null references public.service_requests(id)" in lifecycle and "after insert on public.service_requests" in lifecycle,
    "identifier contract is part of CI": "check-delivery-bus-identifier-contract.py" in workflow,
}
for name, passed in checks.items():
    print(f'{"OK" if passed else "FAIL"}: {name}')
failed = [name for name, passed in checks.items() if not passed]
if failed:
    raise SystemExit(f"{len(failed)} delivery/bus identifier contract(s) failed")
print(f"Delivery/bus identifier contract OK: {len(checks)} checks.")
