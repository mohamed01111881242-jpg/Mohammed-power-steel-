#!/usr/bin/env python3
"""Regression checks for provider sign-in races and stale signed-out workspace data."""
from pathlib import Path
import re

source = Path("provider.html").read_text(encoding="utf-8")
required = [
    "let providerLoadPromise=null,providerSessionEpoch=0,providerSessionUserId=null;",
    "async function loadAll(){",
    "if(providerLoadPromise)return providerLoadPromise;",
    "async function loadAllOnce(){",
    "const sessionEpoch=providerSessionEpoch,sessionUserId=user.id;",
    "if(sessionEpoch!==providerSessionEpoch||!user||user.id!==sessionUserId)return;",
    "providerSessionUserId=user?.id||null",
    "if(nextId!==providerSessionUserId){providerSessionEpoch++;providerSessionUserId=nextId;}",
    "orgs=[];matches=[];offers=[];sessions=[];providerLoadPromise=null;",
    "$('#workspace').classList.add('hidden');$('#authCard').classList.remove('hidden')",
    "function providerSessionIsCurrent(epoch,userId)",
    "const failures=results.map((r,i)=>r.error?{company:eligible[i].name,error:r.error}:null).filter(Boolean);",
]
missing = [fragment for fragment in required if fragment not in source]
if missing:
    raise SystemExit("Provider session lifecycle regression: " + "; ".join(missing))

# Every async loader must reject results from a previous account generation.
for name in [
    "loadMaarefOrganizationReport", "loadMatches", "loadOffers",
    "loadExternalPartnerRequests", "loadOrganizationJobApplications",
    "loadCompanyCourierApplications", "loadCompanyOpenDeliveryRequests",
    "loadDeliveryDispatch", "loadCompanySchedule", "loadNegotiations",
    "loadMyMarketplaceProducts", "loadMyPromotions",
]:
    match = re.search(r"async function " + name + r"\s*\(.*?(?=\n(?:async )?function |\Z)", source, re.S)
    if not match or "providerSessionIsCurrent(sessionEpoch,sessionUserId)" not in match.group(0):
        raise SystemExit(f"Provider stale-session guard missing in {name}")

print("Provider session lifecycle OK: duplicate boot guarded, async loaders reject stale sessions, and signed-out workspace is cleared.")
