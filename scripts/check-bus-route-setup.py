#!/usr/bin/env python3
"""Regression checks for safe bus route creation and activation readiness."""
from pathlib import Path

routes = Path("bus-routes-admin.html").read_text(encoding="utf-8")
admin = Path("bus-admin.html").read_text(encoding="utf-8")

checks = {
    "new routes are saved inactive": "p_is_active:false" in routes,
    "route direction and paired return are saved": "bus_admin_set_route_direction" in routes,
    "stops are saved through the guarded RPC": "bus_admin_save_route_stop" in routes,
    "segment fares are saved through the guarded RPC": "bus_admin_save_segment_fare" in routes,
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
