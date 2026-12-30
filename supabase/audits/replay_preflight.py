#!/usr/bin/env python3
"""Fail-closed static preflight for the isolated Maaref Supabase replay.

This script does not connect to a database, execute SQL, or read secrets.
It intentionally exits non-zero while known replay blockers remain.
"""
from __future__ import annotations

import re
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MIGRATIONS = ROOT / "supabase" / "migrations"
CONFIG = ROOT / "supabase" / "config.toml"
SETUP = ROOT / "supabase" / "SETUP.md"
BASE_SCHEMA = ROOT / "supabase" / "schema.sql"
SUBSCRIPTIONS = ROOT / "supabase" / "subscriptions.sql"
DIRECTORY_BOOTSTRAP = MIGRATIONS / "20261127_directory_and_profiles.sql"

VERSION_RE = re.compile(r"^(\d{14})_(.+)\.sql$")
EXPECTED_BOOTSTRAP_OBJECTS = (
    "public.platform_admins",
    "public.subscription_plans",
    "public.subscriptions",
    "public.subscription_payments",
)
EXPECTED_BASE_OBJECTS = (
    "public.profiles",
    "public.organizations",
    "public.memberships",
    "public.service_requests",
    "public.offers",
    "public.activity_log",
)

# Live-catalog inventory confirms these relations exist in production, but a
# clean-room replay must also have their CREATE TABLE source in the repository.
# Never synthesize a bootstrap from partial catalog notes.
EXPECTED_COURIER_REPLAY_RELATIONS = (
    "platform_courier_profiles",
    "platform_courier_presence",
    "platform_courier_response_metrics",
    "platform_courier_operating_hours",
    "platform_courier_leave_requests",
    "platform_courier_wallet_ledger",
    "platform_courier_payout_requests",
    "platform_delivery_assignments",
    "platform_delivery_dispatch_attempts",
    "platform_delivery_events",
    "courier_monitoring_events",
    "delivery_handoff_proofs",
)

def fail(message: str) -> None:
    print(f"BLOCKER: {message}")

def main() -> int:
    blockers: list[str] = []
    print("Maaref isolated Supabase replay preflight")
    print("Mode: static repository inspection only; no database/network/secrets.")
    print()

    required = [MIGRATIONS, CONFIG, SETUP, BASE_SCHEMA, SUBSCRIPTIONS, DIRECTORY_BOOTSTRAP]
    for path in required:
        if not path.exists():
            blockers.append(f"Required bootstrap/replay input is missing: {path.relative_to(ROOT)}")

    if not MIGRATIONS.is_dir():
        fail("supabase/migrations directory is missing.")
        return 2

    migration_files = sorted(MIGRATIONS.glob("*.sql"))
    versions: dict[str, list[str]] = defaultdict(list)
    unversioned: list[str] = []
    for path in migration_files:
        match = VERSION_RE.match(path.name)
        if match:
            versions[match.group(1)].append(path.name)
        else:
            unversioned.append(path.name)

    duplicate_versions = {version: names for version, names in versions.items() if len(names) > 1}
    print(f"Migration SQL files: {len(migration_files)}")
    print(f"Unique 14-digit versions: {len(versions)}")
    print(f"Duplicate version groups: {len(duplicate_versions)}")
    for version, names in sorted(duplicate_versions.items()):
        blockers.append(f"Duplicate migration version {version}: {', '.join(names)}")
    if unversioned:
        print("Non-versioned SQL files in migrations/: " + ", ".join(unversioned))
        blockers.append("Non-versioned SQL files exist in supabase/migrations; their execution position is undefined.")

    if CONFIG.exists():
        config = CONFIG.read_text(encoding="utf-8")
        if re.search(r"(?m)^\s*\[db\.migrations\]\s*$", config) and re.search(
            r"(?ms)^\s*\[db\.migrations\]\s*\n(?:[^\[]*\n)*?\s*enabled\s*=\s*false\b", config
        ):
            print("Migration auto-replay guard: enabled=false (preserved).")
        else:
            blockers.append("Expected migration replay guard [db.migrations] enabled=false is absent; review config before any local start.")

    if BASE_SCHEMA.exists():
        base = BASE_SCHEMA.read_text(encoding="utf-8")
        missing = [obj for obj in EXPECTED_BASE_OBJECTS if obj.split(".")[-1] not in base]
        if missing:
            blockers.append("Base schema does not visibly declare: " + ", ".join(missing))

    if SUBSCRIPTIONS.exists():
        subs = SUBSCRIPTIONS.read_text(encoding="utf-8")
        missing = [obj for obj in EXPECTED_BOOTSTRAP_OBJECTS if obj.split(".")[-1] not in subs]
        if missing:
            blockers.append("subscriptions.sql does not visibly declare: " + ", ".join(missing))
        if "AFTER supabase/schema.sql" not in subs:
            blockers.append("subscriptions.sql no longer documents its dependency on schema.sql.")

    if SETUP.exists():
        setup = SETUP.read_text(encoding="utf-8")
        if "34" not in setup or "لا تعِد تشغيل" not in setup:
            blockers.append("Historical setup warning about previously applied migrations is missing or changed; re-review bootstrap assumptions.")
        else:
            blockers.append("SETUP.md records historical production migrations whose complete source history is not present/verified for clean-room replay.")

    if DIRECTORY_BOOTSTRAP.exists():
        directory_sql = DIRECTORY_BOOTSTRAP.read_text(encoding="utf-8")
        if "بعد schema.sql" not in directory_sql and "after schema.sql" not in directory_sql.lower():
            blockers.append("Directory/profile bootstrap order is no longer documented as following schema.sql.")
    else:
        blockers.append("One-time directory/profile bootstrap file is missing.")

    # Guard the company-draft migration against duplicated/trailing SQL.
    company_draft = MIGRATIONS / "20261230120000_commercial_company_onboarding_drafts.sql"
    if company_draft.exists():
        draft_sql = company_draft.read_text(encoding="utf-8").rstrip()
        if len(re.findall(r"(?im)^commit\s*;", draft_sql)) != 1 or not draft_sql.endswith("commit;"):
            blockers.append("Company onboarding draft migration must contain exactly one final COMMIT and no trailing SQL fragments.")
        if "activity_code" not in draft_sql or "activity code must use the approved lowercase code format" not in draft_sql:
            blockers.append("Company onboarding draft migration is missing activity-code validation.")

    # catalog. References, ALTER TABLE statements, policies, and RPC bodies do
    # not count as table creation. This is static and deliberately fail-closed.
    sql_sources = [BASE_SCHEMA, SUBSCRIPTIONS, *migration_files]
    create_table_pattern = re.compile(
        r"\bcreate\s+table\s+(?:if\s+not\s+exists\s+)?public\.([a-z_][a-z0-9_]*)",
        re.IGNORECASE,
    )
    created_public_tables: set[str] = set()
    for sql_path in sql_sources:
        if sql_path.exists():
            source_text = sql_path.read_text(encoding="utf-8")
            created_public_tables.update(
                match.group(1).lower()
                for match in create_table_pattern.finditer(source_text)
            )
    missing_platform_tables = [
        name for name in EXPECTED_COURIER_REPLAY_RELATIONS
        if name not in created_public_tables
    ]
    if missing_platform_tables:
        blockers.append(
            "No authoritative CREATE TABLE source was found in bootstrap/migrations for live-catalog courier/platform-delivery relations: "
            + ", ".join(missing_platform_tables)
        )

    print()
    if blockers:
        print(f"RESULT: BLOCKED ({len(blockers)} issue(s)); no SQL replay is permitted.")
        for item in blockers:
            fail(item)
        print()
        print("This preflight is intentionally fail-closed. Resolve each item with a reviewed source-history decision; do not bypass it by enabling migrations.")
        return 1

    print("RESULT: PASS — static checks only. This does not prove migration runtime or RLS safety.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
\\)\\s+then",
            draft_sql,
        ):
            blockers.append("Company onboarding draft migration is missing the complete activity-code validation expression.")

    # Check for authoritative CREATE TABLE sources for the platform courier
    # catalog. References, ALTER TABLE statements, policies, and RPC bodies do
    # not count as table creation. This is static and deliberately fail-closed.
    sql_sources = [BASE_SCHEMA, SUBSCRIPTIONS, *migration_files]
    create_table_pattern = re.compile(
        r"\bcreate\s+table\s+(?:if\s+not\s+exists\s+)?public\.([a-z_][a-z0-9_]*)",
        re.IGNORECASE,
    )
    created_public_tables: set[str] = set()
    for sql_path in sql_sources:
        if sql_path.exists():
            source_text = sql_path.read_text(encoding="utf-8")
            created_public_tables.update(
                match.group(1).lower()
                for match in create_table_pattern.finditer(source_text)
            )
    missing_platform_tables = [
        name for name in EXPECTED_COURIER_REPLAY_RELATIONS
        if name not in created_public_tables
    ]
    if missing_platform_tables:
        blockers.append(
            "No authoritative CREATE TABLE source was found in bootstrap/migrations for live-catalog courier/platform-delivery relations: "
            + ", ".join(missing_platform_tables)
        )

    print()
    if blockers:
        print(f"RESULT: BLOCKED ({len(blockers)} issue(s)); no SQL replay is permitted.")
        for item in blockers:
            fail(item)
        print()
        print("This preflight is intentionally fail-closed. Resolve each item with a reviewed source-history decision; do not bypass it by enabling migrations.")
        return 1

    print("RESULT: PASS — static checks only. This does not prove migration runtime or RLS safety.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
