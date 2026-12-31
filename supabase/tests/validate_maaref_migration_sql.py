from pathlib import Path
import re
from pglast import parse_sql

migration_paths = [
    Path("supabase/migrations/20261231180000_maaref_food_order_domain_foundation.sql"),
    Path("supabase/migrations/20261231190000_maaref_customer_live_delivery_tracking.sql"),
    Path("supabase/migrations/20261229232140_add_platform_courier_weekly_schedules.sql"),
    Path("supabase/migrations/20261231200000_maaref_platform_courier_weekly_schedule_api.sql"),
    Path("supabase/migrations/20261231210000_maaref_food_order_ready_dispatch_atomic.sql"),
    Path("supabase/migrations/20261231220000_maaref_food_order_delivery_quote_approval.sql"),
    Path("supabase/migrations/20270101120000_maaref_platform_deals_and_restaurant_participation.sql"),
]

for migration_path in migration_paths:
    sql = migration_path.read_text(encoding="utf-8")

    assert re.search(r"^begin;\s*$", sql, re.IGNORECASE | re.MULTILINE), f"{migration_path} must start one explicit transaction"
    assert len(re.findall(r"^begin;\s*$", sql, re.IGNORECASE | re.MULTILINE)) == 1, f"{migration_path} must contain exactly one transaction start"
    assert len(re.findall(r"^commit;\s*$", sql, re.IGNORECASE | re.MULTILINE)) == 1, f"{migration_path} must contain exactly one transaction commit"
    assert re.search(r"commit;\s*\Z", sql, re.IGNORECASE), f"no SQL or truncated fragments may follow COMMIT in {migration_path}"

    statements = parse_sql(sql)
    assert len(statements) >= 5, f"{migration_path} unexpectedly contains too few SQL statements"
    print(f"PostgreSQL parser accepted {len(statements)} statements in {migration_path}")
