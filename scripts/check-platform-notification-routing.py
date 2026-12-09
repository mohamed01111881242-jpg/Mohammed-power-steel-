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

admin = Path("admin.html").read_text(encoding="utf-8")
assert 'data-maaref-app="owner-admin"' in admin, "Owner app must identify its role for safe notification routing"
assert 'data-notification-host' in admin, "Owner notification bell must mount in the dedicated header action slot"
assert 'href="./customer.html"' not in admin and 'href="./app.html"' not in admin, "Owner dashboard must not navigate directly into the customer app"
assert "document.body.dataset.maarefApp==='owner-admin'" in shared, "Owner notification clicks must stay within the owner app allowlist"
assert "bus-routes-admin.html" in shared, "Owner notification routes must include the bus route administration page"
assert "destination.origin!==location.origin" in shared, "Notification navigation must reject cross-origin destinations"
assert "right:0;left:auto" in shared, "Notification panel must be anchored to the right edge of its bell"

return_nav = Path("maaref-return-nav.js").read_text(encoding="utf-8")
assert "owner-admin" in return_nav and "supervisor" in return_nav, "Secondary workspaces must provide owner and supervisor return routes"
for filename in ["provider.html", "bus-admin.html", "bus-routes-admin.html", "city-admin.html", "ai-workforce.html"]:
    page = Path(filename).read_text(encoding="utf-8")
    assert "maaref-return-nav.js" in page, f"{filename} must load return navigation"
assert "from=supervisor" in supervisor, "Supervisor transport and city links must preserve a return route"
assert "cp maaref-return-nav.js www/" in workflow, "Supervisor APK must package return navigation"
assert "cp bus-admin.html bus-routes-admin.html city-admin.html www/" in workflow, "Supervisor APK must include every bus administration destination"
assert "async function loadReadOnlyModule(id)" in supervisor, "Supervisor non-operational modules must show actual read-only records"
assert "عرض صلاحياتي" not in supervisor, "Supervisor module cards must not advertise a dead placeholder action"

print("Platform owner/supervisor notification routing and supervisor APK notification assets: OK")
