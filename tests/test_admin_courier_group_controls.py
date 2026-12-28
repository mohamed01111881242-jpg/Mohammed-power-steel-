import re
import shutil
import subprocess
import tempfile
from html.parser import HTMLParser
from pathlib import Path

HTML = Path("admin.html").read_text(encoding="utf-8")

REQUIRED_IDS = {
    "adminCourierGroupSupervisor",
    "adminCourierGroupSupervisorSave",
    "adminCourierGroupShiftStartForm",
    "adminCourierGroupShiftLabel",
    "adminCourierGroupShiftTime",
    "adminCourierGroupShiftRadius",
    "adminCourierGroupShiftCity",
    "adminCourierGroupShiftLat",
    "adminCourierGroupShiftLng",
    "adminCourierGroupShiftPickMap",
    "adminCourierGroupShiftStatus",
    "adminCourierAttendanceAlertOversight",
    "adminCourierAttendanceAlertsRefresh",
    "adminCourierAttendanceAlertDate",
    "adminCourierAttendanceAlertAckFilter",
    "adminCourierAttendanceAlertMetrics",
    "adminCourierAttendanceAlertStatus",
    "adminCourierAttendanceAlertRows",
}

class IdParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids = []
    def handle_starttag(self, tag, attrs):
        values = dict(attrs)
        if values.get("id"):
            self.ids.append(values["id"])

parser = IdParser()
parser.feed(HTML)
missing = REQUIRED_IDS - set(parser.ids)
assert not missing, f"Missing courier group controls: {sorted(missing)}"
duplicates = sorted(x for x in REQUIRED_IDS if parser.ids.count(x) != 1)
assert not duplicates, f"Courier group control IDs must be unique: {duplicates}"

for rpc in (
    "admin_set_courier_zone_group_supervisor",
    "admin_set_courier_zone_group_shift_start",
    "admin_get_courier_zone_group_shift_settings",
    "geo_list_active_admin_places",
    "admin_assign_courier_zone_group_weekly",
    "admin_list_courier_supervisor_attendance_alerts",
):
    assert rpc in HTML, f"Missing admin RPC integration: {rpc}"

assert "p_start_time:null" in HTML, "Weekly assignment must use the saved group shift time."
assert "shiftStartPickPoint" in HTML, "Map point-picking mode is missing."
assert "p_acknowledged:ackValue" in HTML, "Admin alert acknowledgement filter is not wired."
assert "await loadCourierAttendanceAlertOversight();" in HTML, "Admin alert oversight must load with courier administration."

match = re.search(
    r"<script>\s*/\* Admin courier onboarding codes and weekly start-point control \*/(.*?)</script>",
    HTML,
    flags=re.DOTALL,
)
assert match, "Could not locate the courier administration script."
node = shutil.which("node")
assert node, "Node.js is required for inline JavaScript syntax validation."
with tempfile.NamedTemporaryFile("w", suffix=".js", encoding="utf-8", delete=False) as handle:
    handle.write(match.group(1))
    path = handle.name
try:
    result = subprocess.run([node, "--check", path], capture_output=True, text=True)
    assert result.returncode == 0, result.stderr or result.stdout
finally:
    Path(path).unlink(missing_ok=True)

print("Courier group supervisor and fixed shift-start UI checks passed.")

assert "تصعيد للإدارة — تجاوز 15 دقيقة" in HTML, "15-minute admin escalation indicator is missing."
assert "ageMinutes>=15" in HTML, "Escalation threshold must be 15 minutes."
assert "setInterval" in HTML and "loadCourierAttendanceAlertOversight" in HTML, "Escalation status must refresh automatically."

assert "admin_ack_courier_attendance_escalation" in HTML, "Admin escalation acknowledgement RPC is not wired."
assert "data-admin-attendance-escalation-ack" in HTML, "Admin escalation acknowledgement control is missing."
assert "تصعيدات إدارية معلقة" in HTML, "Admin pending-escalation metric is missing."

assert "ageMinutes>=15" in HTML, "Admin escalation policy must remain visible to administrators."
