#!/usr/bin/env python3
"""Static contract test for courier extra-shift and swap approval flow."""
from pathlib import Path

courier = Path("courier.html").read_text(encoding="utf-8")
admin = Path("admin.html").read_text(encoding="utf-8")
sql = Path("supabase/migrations/20261206040000_courier_shift_requests.sql").read_text(encoding="utf-8")

checks = {
    "courier creates requests through the secured RPC": "create_courier_shift_request" in courier,
    "company shift requests use the selected organization": "selectedOrganizationId" in courier and "p_organization_id:selectedOrganizationId" in courier,
    "company shift requests stop if no company is selected": "اختر شركة التوصيل المرتبط بها طلب الوردية أولًا" in courier,
    "courier lists only its own/counterpart requests through RPC": "list_my_courier_shift_requests" in courier,
    "counterpart consent is a separate step": "respond_courier_shift_swap" in courier,
    "admin loads requests awaiting review": "admin_list_courier_shift_requests" in admin,
    "admin decision uses the review RPC": "admin_review_courier_shift_request" in admin,
    "database requires authenticated request owner": "auth.uid()" in sql and "requester_user_id" in sql,
    "company swaps are constrained to same organization": "المندوب الآخر ليس ضمن نفس شركة التوصيل" in sql,
    "admin review is platform-admin guarded": "private.is_platform_admin()" in sql,
    "approved shift requests affect schedule checks": Path("supabase/migrations/20261206041000_apply_courier_shift_requests_to_availability.sql").exists(),
}
failed = [name for name, ok in checks.items() if not ok]
for name, ok in checks.items():
    print(("PASS" if ok else "FAIL") + " - " + name)
if failed:
    raise SystemExit("Courier shift contract checks failed: " + "; ".join(failed))
print("Courier shift request and approval static contract: PASS")
