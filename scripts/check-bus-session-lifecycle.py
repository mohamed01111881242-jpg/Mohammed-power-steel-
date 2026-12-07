#!/usr/bin/env python3
"""Regression checks for bus customer/driver session races."""
from pathlib import Path
import re

source = Path("bus.html").read_text(encoding="utf-8")
required = [
    "let busSessionEpoch=0,busSessionUserId=null,busBootPromise=null;",
    "function busSessionIsCurrent(epoch,userId)",
    "const initialBusSessionEpoch=busSessionEpoch;",
    "if(busSessionEpoch!==initialBusSessionEpoch)return;",
    "if(event==='SIGNED_OUT')busSessionEpoch++;",
    "if(nextId!==busSessionUserId){busSessionEpoch++;busSessionUserId=nextId;busBootPromise=null;}",
    "activeTrip=null;driverProfile=null;lastTrips=[];pickup=null;dropoff=null;",
    "if(channel){db.removeChannel(channel);channel=null;}",
]
missing = [item for item in required if item not in source]
if missing:
    raise SystemExit("Bus session lifecycle regression: " + "; ".join(missing))

for name in ["boot", "refreshCustomer", "refreshDriver", "refreshBookings"]:
    match = re.search(r"async function " + name + r"\s*\(.*?(?=\n(?:async )?function |\Z)", source, re.S)
    if not match or "busSessionIsCurrent(" not in match.group(0):
        raise SystemExit(f"Bus stale-session guard missing in {name}")

print("Bus session lifecycle OK: bootstrap deduplicated, initial auth race rejected, and stale customer/driver loads discarded.")
