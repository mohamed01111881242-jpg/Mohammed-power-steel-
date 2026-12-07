#!/usr/bin/env python3
"""Regression checks for courier auth races and stale account data."""
from pathlib import Path
import re

source = Path("courier.html").read_text(encoding="utf-8")
required = [
    "let courierSessionEpoch=0,courierSessionUserId=null,courierLoadPromise=null;",
    "function courierSessionIsCurrent(epoch,userId)",
    "if(courierLoadPromise)return courierLoadPromise;",
    "async function loadOrgsOnce(){",
    "if(!courierSessionIsCurrent(sessionEpoch,sessionUserId))return;",
    "const initialCourierEpoch=courierSessionEpoch;",
    "if(courierSessionEpoch!==initialCourierEpoch)return;",
    "if(event==='SIGNED_OUT'||nextId!==courierSessionUserId){courierSessionEpoch++;courierSessionUserId=nextId;courierLoadPromise=null;}",
    "orgs=[];tasks=[];freeCourierProfile=null;freeCourierTasks=[];stopFreeCourierAlert();",
    "$('#workspace').classList.add('hidden');$('#authCard').classList.remove('hidden');",
]
missing = [item for item in required if item not in source]
if missing:
    raise SystemExit("Courier session lifecycle regression: " + "; ".join(missing))

for name in ["loadOrgsOnce", "loadFreeCourierTasks", "loadFreeCourierWorkspace", "loadTasks"]:
    match = re.search(r"async function " + name + r"\s*\(.*?(?=\n(?:async )?function |\Z)", source, re.S)
    if not match or "courierSessionIsCurrent(sessionEpoch,sessionUserId)" not in match.group(0):
        raise SystemExit(f"Courier stale-session guard missing in {name}")

print("Courier session lifecycle OK: duplicate bootstrap guarded, sign-out invalidation verified, and stale async results discarded.")
