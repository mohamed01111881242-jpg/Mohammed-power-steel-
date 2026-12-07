#!/usr/bin/env python3
"""Static safety contracts for the notification dispatcher."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = (root / "supabase/functions/maaref-notification-dispatcher/index.ts").read_text(encoding="utf-8")
lease_proposal = (root / "docs/database/MAAREF_NOTIFICATION_JOB_LEASE_MIGRATION_PROPOSAL.sql").read_text(encoding="utf-8")

checks = {
    "WhatsApp links must use the dedicated resolver": "resolveNotificationUrl(targetPath, baseUrl)" in source,
    "Configured app base URL must use HTTPS": 'base.protocol !== "https:"' in source,
    "Absolute URLs must be rejected": "test(targetPath)" in source and "targetPath.startsWith" in source,
    "Resolved links must stay on the configured origin": "resolved.origin !== base.origin" in source,
    "WhatsApp recipient must be normalized to digits": 'phone.replace(/\\D/g, "")' in source,
    "Empty WhatsApp recipient must be rejected": "if (!normalizedPhone)" in source,
    "WhatsApp requires explicit enabled preference and consent": "prefs?.whatsapp_enabled" in source and "prefs?.whatsapp_consent_at" in source,
    "Push disabled preference must be honored": "prefs?.push_enabled === false" in source,
    "Expired push endpoints must be removed": "statusCode === 404 || statusCode === 410" in source,
    "Retry limit must be bounded": "attempts >= 5" in source,
    "Concurrent dispatchers must claim only pending jobs": '.eq("status", "pending").select("id")' in source,
    "Claims must set a lease timestamp": "claimed_at: now" in source,
    "Expired processing leases must be returned to pending": "expired notification dispatch lease" in source and '.eq("status", "processing")' in source and '.lt("claimed_at", staleBefore)' in source,
    "Expired lease recovery must clear claimed_at": "claimed_at: null" in source,
    "Lease schema proposal adds claimed_at safely": "add column if not exists claimed_at timestamptz" in lease_proposal,
    "Lease schema proposal indexes processing jobs": "where status = 'processing'" in lease_proposal,
}

failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(f'{"OK" if passed else "FAIL"}: {name}')
if failed:
    raise SystemExit(f"{len(failed)} notification safety contract(s) failed")
print(f"Notification dispatcher safety contracts OK: {len(checks)} checks.")
