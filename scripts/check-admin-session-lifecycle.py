#!/usr/bin/env python3
"""Guard admin dashboards against duplicate initialization and stale signed-out views."""
from pathlib import Path

checks = {
    "city-admin.html": [
        "async function bootOnce()",
        "let bootPromise=null;async function boot()",
        "if(bootPromise)return bootPromise",
        "if(!$('dashboard').classList.contains('hidden'))return",
        "db.auth.onAuthStateChange((_,s)=>{if(s?.user)boot();else{",
        "$('dashboard').classList.add('hidden');$('auth').classList.remove('hidden')",
        "window.canManageCity=false",
    ],
    "bus-admin.html": [
        "async function bootOnce()",
        "let bootPromise=null;async function boot()",
        "if(bootPromise)return bootPromise",
        "if(!$('dashboard').classList.contains('hidden'))return",
        "db.auth.onAuthStateChange((_,s)=>{if(s?.user)boot();else{",
        "$('dashboard').classList.add('hidden');$('auth').classList.remove('hidden')",
        "window.canManageBus=false",
        "if(channel){db.removeChannel(channel);channel=null;}",
    ],
    "bus-routes-admin.html": [
        "async function bootOnce()",
        "let bootPromise=null;async function boot()",
        "if(bootPromise)return bootPromise",
        "if(!$('dashboard').classList.contains('hidden'))return",
        "db.auth.onAuthStateChange((_,s)=>{if(s?.user)boot();else{",
        "$('dashboard').classList.add('hidden');$('auth').classList.remove('hidden')",
        "canManage=false;selectedRoute=null;stops=[];fares=[];routeRows=[];fareRules=[];",
    ],
}

errors = []
for filename, required in checks.items():
    source = Path(filename).read_text(encoding="utf-8")
    for fragment in required:
        if fragment not in source:
            errors.append(f"{filename}: missing session lifecycle guard: {fragment}")

if errors:
    raise SystemExit("\n".join(errors))

print("Admin session lifecycle OK: city, bus operations, and bus routes guard duplicate boot and signed-out state.")
