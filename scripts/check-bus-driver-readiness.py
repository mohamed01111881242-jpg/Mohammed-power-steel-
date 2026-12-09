#!/usr/bin/env python3
"""Prevent bus readiness from passing without an approved active driver."""
from pathlib import Path

source = Path("bus-admin.html").read_text(encoding="utf-8")
required = [
    "const approvedActiveDrivers=drivers.filter(x=>x.approval_status==='approved'&&x.is_active===true).length;",
    "values.push(approvedActiveDrivers);",
    "{ok:approvedActiveDrivers>0,label:'وجود سائق واحد معتمد ونشط على الأقل'}",
    "const ready=checks.every(x=>x.ok);",
    "لا تبدأ استقبال حجوزات عامة قبل استكمال البيانات الناقصة",
]
missing = [item for item in required if item not in source]
if missing:
    raise SystemExit("Bus launch readiness contract failed: " + "; ".join(missing))
print("Bus launch readiness OK: active route, stops, fares, tariff and at least one approved active driver are required.")
