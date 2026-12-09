#!/usr/bin/env python3
"""Evidence-based release readiness report; missing capabilities are never called ready."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]

def has(path):
    return (root / path).exists()

def contains(path, token):
    p = root / path
    return p.exists() and token in p.read_text(encoding="utf-8", errors="replace")

migration_dir = root / "supabase/migrations"
sql_files = list(migration_dir.glob("*.sql")) if migration_dir.is_dir() else []
has_teaching_schema = any(
    "teaching_sessions" in p.read_text(encoding="utf-8", errors="replace")
    for p in sql_files
)
has_education_ui = any(has(p) for p in (
    "education.html", "teacher.html", "student.html", "classroom.html"
))
bus_admin = (root / "bus-admin.html").read_text(encoding="utf-8", errors="replace") if has("bus-admin.html") else ""
has_driver_document_schema = any(
    "bus_driver_documents" in p.read_text(encoding="utf-8", errors="replace")
    or "driver_document_reviews" in p.read_text(encoding="utf-8", errors="replace")
    for p in sql_files
)
has_driver_document_upload_ui = any(
    token in bus_admin for token in ("bus_driver_documents", "driver-document-upload", "مستند جديد")
)
has_driver_expiry_server_guard = any(
    "bus_start_trip" in p.read_text(encoding="utf-8", errors="replace")
    and ("expires_at" in p.read_text(encoding="utf-8", errors="replace")
         or "valid_until" in p.read_text(encoding="utf-8", errors="replace"))
    for p in sql_files
)
has_driver_documents = (
    has_driver_document_schema and has_driver_document_upload_ui
    and has_driver_expiry_server_guard
)

# General company/platform shift logging is separate from weekly geofence
# attendance and temporary-booking attendance.
has_general_courier_attendance_schema = any(
    "courier_shift_attendance" in p.read_text(encoding="utf-8", errors="replace")
    and "record_courier_shift_event" in p.read_text(encoding="utf-8", errors="replace")
    for p in sql_files
)
courier_ui = (root / "courier.html").read_text(encoding="utf-8", errors="replace") if has("courier.html") else ""
has_general_courier_attendance_ui = (
    "courierShiftAttendance" in courier_ui
    and all(token in courier_ui for token in ("check_in", "break_start", "break_end", "check_out"))
)

checks = [
    ("Core customer/provider apps", has("customer.html") and has("provider.html"),
     "Entry points exist; this is not an end-to-end transaction test."),
    ("Courier and bus apps", has("courier.html") and has("bus-admin.html"),
     "Interfaces exist; live dispatch and real-device acceptance remain separate."),
    ("Education MVP", has_education_ui and has_teaching_schema,
     "Teacher/student/guardian UI and teaching-session schema are not both present."),
    ("Driver document workflow", has_driver_documents,
     "Requires a document registry, upload/review UI and expiry enforcement inside the server-side trip-start path."),
    ("General courier shift attendance", has_general_courier_attendance_schema and has_general_courier_attendance_ui,
     "Requires a separate company/platform shift ledger with check-in, break start/end and check-out; weekly start-point and temporary-booking attendance do not satisfy this."),
    ("Notification delivery", has("supabase/functions/maaref-notification-dispatcher/index.ts")
     and has("maaref-notifications.js"),
     "Code exists, but live audit found 18 pending jobs and zero registered push devices; secrets and real-device tests remain."),
    ("Automated regression suite", has(".github/workflows/validate-platform-js.yml")
     and has("scripts/check-notification-dispatcher-contract.py")
     and has("scripts/check-order-lifecycle-events.py"),
     "CI validates static contracts and syntax, not production journeys or physical-device behavior."),
]

print("MAAREF RELEASE READINESS — EVIDENCE GATE")
blocked = 0
for name, present, note in checks:
    if name in ("Education MVP", "Driver document workflow", "General courier shift attendance") and not present:
        status = "BLOCKED"
    elif name == "Notification delivery" and present:
        status = "PARTIAL"
    else:
        status = "PRESENT" if present else "MISSING"
    if status in ("BLOCKED", "PARTIAL", "MISSING"):
        blocked += 1
    print(f"{status}: {name} — {note}")
print(f"Reviewed {len(checks)} release areas; {blocked} are blocked, partial or missing.")
print("Informational gate only: not a production-readiness percentage.")
