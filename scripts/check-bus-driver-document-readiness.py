#!/usr/bin/env python3
"""Fail-closed regression checks for bus launch readiness and driver document controls."""
from pathlib import Path

source = Path("bus-admin.html").read_text(encoding="utf-8")
required = [
    "مستندات السائقين وصلاحيتها",
    "const verifiedDriverDocuments=0;",
    "values.push(verifiedDriverDocuments);",
    "{ok:false,label:'رفع ومراجعة مستندات السائقين وتواريخ صلاحيتها (غير منفذ بعد)'}",
    "const ready=checks.every(x=>x.ok);",
]
missing = [item for item in required if item not in source]
if missing:
    raise SystemExit("Bus driver-document fail-closed regression: " + "; ".join(missing))

# Never imply document approval exists until a private registry, review workflow,
# expiry enforcement, and signed access have actually been implemented.
if "verifiedDriverDocuments>0" in source:
    raise SystemExit("Unverified document count must not be treated as proof of driver compliance.")

print("Bus driver-document readiness OK: launch remains blocked until secure document review and expiry checks are implemented.")
