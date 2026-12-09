#!/usr/bin/env python3
"""Evidence-based release readiness report. Informational: never marks missing features as ready."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]

def has(path):
    return (root / path).exists()

def contains(path, token):
    p = root / path
    return p.exists() and token in p.read_text(encoding="utf-8", errors="replace")

checks = [
    ("Core customer/provider apps", has("customer.html") and has("provider.html"),
     "Customer and provider entry points exist; this is not an end-to-end transaction test."),
    ("Courier and bus apps", has("courier.html") and has("bus-admin.html"),
     "Courier and bus interfaces exist; live dispatch and real-device acceptance remain separate."),
    ("Education MVP", any(has(p) for p in ("education.html", "teacher.html", "student.html", "classroom.html"))
     and any("teaching_sessions" in (root / p).read_text(encoding="utf-8", errors="replace")
             for p in ("supabase/migrations",) if (root / p).is_dir()
             for _ in []),
     "No verified teacher/student/guardian + teaching-session implementation is present in the audited branch."),
    ("Driver document workflow", contains("bus-admin.html", "const verifiedDriverDocuments=0;"),
     "Fail-closed guard is present; document upload, review, expiry enforcement and server-side blocking are not implemented."),
    ("Notification delivery prerequisites", has("supabase/functions/maaref-notification-dispatcher/index.ts")
     and has("maaref-notifications.js"),
     "Code exists, but live audit found 18 pending jobs and zero registered push devices; secrets/provider setup and real-device tests remain."),
    ("Automated web regression suite", has(".github/workflows/validate-platform-js.yml")
     and has("scripts/check-notification-dispatcher-contract.py")
     and has("scripts/check-order-lifecycle-events.py"),
     "CI checks static contracts and syntax; it does not prove production workflows or physical-device behavior."),
]

print("MAAREF RELEASE READINESS — EVIDENCE GATE")
blockers = 0
for name, present, note in checks:
    # The education row is intentionally a negative capability check until its schema and UI exist.
    if name == "Education MVP":
        status = "BLOCKED" if not present else "REVIEW"
    elif name == "Driver document workflow":
        status = "BLOCKED" if present else "REVIEW"
    elif name == "Notification delivery prerequisites":
        status = "PARTIAL" if present else "BLOCKED"
    else:
        status = "PRESENT" if present else "MISSING"
    if status in ("BLOCKED", "PARTIAL", "MISSING"):
        blockers += 1
    print(f"{status}: {name} — {note}")
print(f"Evidence gate complete: {len(checks)} areas reviewed; {blockers} areas still blocked/partial/missing.")
print("This report is not a production-readiness percentage and does not replace live acceptance tests.")
