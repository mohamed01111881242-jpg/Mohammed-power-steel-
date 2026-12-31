from pathlib import Path
import re
from pglast import parse_sql

migration_path = Path("supabase/migrations/20261231180000_maaref_food_order_domain_foundation.sql")
sql = migration_path.read_text(encoding="utf-8")

assert re.search(r"^begin;\\s*$", sql, re.IGNORECASE | re.MULTILINE), "migration must start one explicit transaction"
assert len(re.findall(r"^begin;\\s*$", sql, re.IGNORECASE | re.MULTILINE)) == 1, "migration must contain exactly one transaction start"
assert len(re.findall(r"^commit;\\s*$", sql, re.IGNORECASE | re.MULTILINE)) == 1, "migration must contain exactly one transaction commit"
assert re.search(r"commit;\\s*\\Z", sql, re.IGNORECASE), "no SQL or truncated fragments may follow COMMIT"

statements = parse_sql(sql)
assert len(statements) >= 20, "migration unexpectedly contains too few SQL statements"
print(f"PostgreSQL parser accepted {len(statements)} statements in {migration_path}")
