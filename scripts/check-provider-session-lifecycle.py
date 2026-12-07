#!/usr/bin/env python3
"""Regression checks for provider sign-in races and stale signed-out workspace data."""
from pathlib import Path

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
]
missing = [fragment for fragment in required if fragment not in source]
if missing:
    raise SystemExit("Provider session lifecycle regression: " + "; ".join(missing))
print("Provider session lifecycle OK: duplicate boot guarded and stale session results discarded.")
