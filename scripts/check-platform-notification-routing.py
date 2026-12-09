from pathlib import Path

migration = Path("supabase/migrations/20261209100000_platform_admin_supervisor_notifications.sql").read_text(encoding="utf-8")
supervisor = Path("supervisor.html").read_text(encoding="utf-8")
workflow = Path(".github/workflows/build-supervisor-apk.yml").read_text(encoding="utf-8")
shared = Path("maaref-notifications.js").read_text(encoding="utf-8")

required_migration_tokens = [
    "private.queue_platform_staff_notification",
    "public.platform_admins",
    "public.platform_admin_staff",
    "maaref_notify_platform_new_profile",
    "maaref_notify_platform_new_organization",
    "maaref_notify_platform_new_membership",
    "maaref_notify_platform_delivery_status",
    "maaref_notify_platform_bus_status",
    "'users.read'",
    "'organizations.read'",
    "'delivery.read'",
    "'couriers.read'",
    "'transport.read'",
]
for token in required_migration_tokens:
    assert token in migration, f"Missing platform notification routing contract: {token}"

assert 'src="./maaref-notifications.js' in supervisor, "Supervisor page must load shared notification center"
assert "cp maaref-notifications.js sw.js www/" in workflow, "Supervisor APK must package notification client and push worker"
assert "'./sw.js'" in shared, "Shared notification center must register the packaged push worker"

assert "window.MAAREF_ADMIN_DB" in shared and "typeof cloud" in shared, "Admin notification center must reuse the admin Supabase client"
assert "document.querySelector('.top-actions')" in shared, "Supervisor notification bell must be mounted in the visible app header"

print("Platform owner/supervisor notification routing and supervisor APK notification assets: OK")
