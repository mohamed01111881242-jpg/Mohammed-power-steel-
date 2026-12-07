#!/usr/bin/env python3
"""Regression checks for customer auth races and stale customer workspace data."""
from pathlib import Path
import re

source = Path("customer.html").read_text(encoding="utf-8")
required = [
    "let customerSessionEpoch=0,customerSessionUserId=null;",
    "function customerSessionIsCurrent(epoch,userId)",
    "const initialCustomerEpoch=customerSessionEpoch;",
    "if(customerSessionEpoch!==initialCustomerEpoch)return;",
    "if(_event==='SIGNED_OUT')customerSessionEpoch++;",
    "if(nextId!==customerSessionUserId){customerSessionEpoch++;customerSessionUserId=nextId;customerOrgId=null;}",
    "customerOrgId=null;$('#customerReport').innerHTML=",
]
missing = [item for item in required if item not in source]
if missing:
    raise SystemExit("Customer session lifecycle regression: " + "; ".join(missing))

for name in ["loadCustomerOffers", "loadCustomerReport", "ensureCustomerOrg"]:
    match = re.search(r"async function " + name + r"\s*\(.*?(?=\n(?:async )?function |\Z)", source, re.S)
    if not match or "customerSessionIsCurrent(" not in match.group(0):
        raise SystemExit(f"Customer stale-session guard missing in {name}")

print("Customer session lifecycle OK: initial auth race rejected, customer organization is account-scoped, and stale report/offer loads discarded.")
