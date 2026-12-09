#!/usr/bin/env python3
"""Regression checks: company-scoped courier actions must use the selected membership.
This script is wired into validate-platform-js.yml."""
from pathlib import Path

source = Path("courier.html").read_text(encoding="utf-8")
required = [
    "function selectedCourierOrganization(){",
    "function selectedCourierOrganizationId(){return selectedCourierOrganization()?.id||null;}",
    "const company=selectedCourierOrganization();",
    "organizationId=selectedCourierOrganizationId();",
    "orgId=selectedCourierOrganizationId();",
    "p_organization_id:isCompany?selectedCourierOrganizationId():null",
    "updateCourierCommandHub();await Promise.all([loadCourierHours(),syncCourierPresenceState(),loadCourierOrderEarnings(),loadTasks(),loadCourierAiReport()]);",
]
missing = [item for item in required if item not in source]
if missing:
    raise SystemExit("Selected courier organization contract failed: " + "; ".join(missing))

if "organizationId=orgs[0]?.id||null" in source or "orgId=orgs[0]?.id||null" in source or "p_organization_id:isCompany?orgs[0].id:null" in source:
    raise SystemExit("A company-scoped courier action still hardcodes the first membership.")

print("Selected courier organization contract OK: SOS, support, earnings and command hub follow the selected company.")
