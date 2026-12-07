#!/usr/bin/env python3
"""Regression checks for safe bus route creation and activation readiness."""
from pathlib import Path

routes = Path("bus-routes-admin.html").read_text(encoding="utf-8")
admin = Path("bus-admin.html").read_text(encoding="utf-8")

checks = {
    "new routes are saved inactive": "p_is_active:false" in routes,
    "route direction and paired return are saved": all(token in routes for token in ("bus_admin_set_route_direction", "p_route_group_name", "p_direction", "p_paired_route_id")),
    "route save uses the live RPC parameter contract": all(token in routes for token in ("p_fare_rule_id:fare", "p_route_name:name", "p_description:", "p_is_active:false")),
    "route activation uses the live RPC parameter contract": "p_route_id:r.id,p_is_active:!r.is_active" in routes,
    "stops are saved through the guarded RPC": all(token in routes for token in ("bus_admin_save_route_stop", "p_route_id:", "p_stop_order:", "p_stop_name:", "p_district_name:", "p_stop_type:", "p_lat:", "p_lng:", "p_expected_minutes:")),
    "segment fares are saved through the guarded RPC": all(token in routes for token in ("bus_admin_save_segment_fare", "p_from_stop_id:from", "p_to_stop_id:to", "p_fare_per_seat:amount")),
    "activation is a separate explicit action": "bus_admin_set_route_active" in routes,
    "readiness requires active routes": ".eq('is_active',true)" in admin and "الخطوط النشطة" in admin,
    "readiness requires at least two active stops": "values[1]>=2" in admin,
    "readiness requires approved segment fares": "values[2]>0" in admin,
    "readiness requires an active reference fare": "values[3]>0" in admin,
}
failed = [name for name, ok in checks.items() if not ok]
for name, ok in checks.items():
    print(("OK" if ok else "FAIL") + ": " + name)
if failed:
    raise SystemExit("Bus route setup regression: " + "; ".join(failed))
print("Bus route setup contract OK.")
