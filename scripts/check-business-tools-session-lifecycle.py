#!/usr/bin/env python3
"""Regression checks for restaurant/delivery business tools session races."""
from pathlib import Path
import re

source = Path("business-tools.html").read_text(encoding="utf-8")
required = [
    "let user=null,orgs=[],current=null,businessSessionEpoch=0,businessSessionUserId=null,businessBootPromise=null;",
    "function businessSessionIsCurrent(epoch,userId)",
    "if(businessBootPromise)return businessBootPromise;",
    "const initialBusinessEpoch=businessSessionEpoch;",
    "if(businessSessionEpoch!==initialBusinessEpoch||error)return;",
    "if(event==='SIGNED_OUT'||nextId!==businessSessionUserId){businessSessionEpoch++;businessSessionUserId=nextId;businessBootPromise=null;}",
    "orgs=[];current=null;window.menuRows=[];window.areaRows=[];window.restaurantPartners=[];",
]
missing = [item for item in required if item not in source]
if missing:
    raise SystemExit("Business tools session lifecycle regression: " + "; ".join(missing))

for name in ["boot", "chooseOrg"]:
    match = re.search(r"async function " + name + r"\s*\(.*?(?=\n(?:async )?function |\Z)", source, re.S)
    if not match or "businessSessionIsCurrent(" not in match.group(0):
        raise SystemExit(f"Business tools stale-session guard missing in {name}")

print("Business tools session lifecycle OK: boot deduplicated and organization loads reject stale account results.")
