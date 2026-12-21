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
