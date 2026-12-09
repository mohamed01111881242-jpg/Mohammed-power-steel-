#!/usr/bin/env python3
"""Static contracts for the branch-only courier shift reminder scheduler draft."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sql = (root / "docs/sql/MAAREF_COURIER_SHIFT_REMINDER_SCHEDULER_DRAFT.sql").read_text(encoding="utf-8")

required = {
    "30-minute pre-shift reminder": "('t30', -30",
    "10-minute pre-shift reminder": "('t10', -10",
    "at-start reminder": "('start', 0",
    "5-minute lateness escalation": "('late5', 5",
    "15-minute lateness escalation": "('late15', 15",
    "Cairo local shift timezone": "at time zone 'Africa/Cairo'",
    "notification event idempotency": "on conflict (user_id, event_key) do nothing",
    "job channel idempotency": "on conflict (notification_id, channel) do nothing",
    "future delivery uses existing next_attempt_at": "notification_id, user_id, channel, status, next_attempt_at",
    "attendance cancels pending reminders": "after insert on public.courier_start_attendance",
    "assignment changes cancel pending reminders": "after update of is_active, active_from, active_until, start_time or delete",
    "company escalation is organization-scoped": "m.organization_id = v_assignment.organization_id",
    "platform escalation uses platform admin table": "from public.platform_admins pa",
    "reminders are not sent to the courier after attendance": "private.cancel_courier_shift_reminders(new.assignment_id, new.work_date)",
    "scheduler is not exposed to authenticated clients": "revoke all on function private.schedule_courier_shift_reminders(integer) from public, anon, authenticated",
    "scheduler execution is restricted to postgres": "grant execute on function private.schedule_courier_shift_reminders(integer) to postgres",
}
checks = {name: token in sql for name, token in required.items()}
checks["draft clearly blocks production application before reconciliation"] = "DO NOT APPLY TO PRODUCTION" in sql
checks["scheduler cron is documented but not automatically installed"] = "-- select cron.schedule(" in sql
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(f'{"OK" if passed else "FAIL"}: {name}')
if failed:
    raise SystemExit(f"{len(failed)} courier reminder scheduler contract(s) failed")
print(f"Courier reminder scheduler contracts OK: {len(checks)} checks.")
