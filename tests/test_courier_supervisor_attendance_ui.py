import re
import shutil
import subprocess
import tempfile
from html.parser import HTMLParser
from pathlib import Path

HTML = Path("courier.html").read_text(encoding="utf-8")

class IdParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids = []
        self.links = []
    def handle_starttag(self, tag, attrs):
        values = dict(attrs)
        if values.get("id"):
            self.ids.append(values["id"])
        if tag == "a" and values.get("href"):
            self.links.append(values["href"])

parser = IdParser()
parser.feed(HTML)
required = {
    "courierSupervisorNav",
    "courier-supervisor-attendance",
    "courierSupervisorWorkDate",
    "courierSupervisorAttendanceRefresh",
    "courierSupervisorAttendanceStatus",
    "courierSupervisorAttendanceRows",
    "courierSupervisorAlertsStatus",
    "courierSupervisorAlertsRows",
}
missing = required - set(parser.ids)
assert not missing, f"Missing supervisor UI elements: {sorted(missing)}"
assert all(parser.ids.count(item) == 1 for item in required), "Supervisor UI IDs must be unique."
assert re.search(r'id="courierSupervisorNav"[^>]*hidden', HTML), "Supervisor navigation must remain hidden until access is confirmed."
assert "#courier-supervisor-attendance" in parser.links
assert "supervisor_list_my_courier_group_attendance" in HTML
assert "supervisor_list_my_courier_attendance_alerts" in HTML
assert "supervisor_ack_courier_attendance_alert" in HTML
assert "data-supervisor-alert-ack" in HTML
assert "window.MAAREF_AI_DB" in HTML

match = re.search(r'<script id="maaref-courier-supervisor-attendance">(.*?)</script>', HTML, re.S)
assert match, "Supervisor attendance UI script is missing."
script = match.group(1)
assert "member_display_name" in script, "Supervisor roster should use a display label rather than a raw UUID."
assert "nav.hidden=!hasSupervisorAccess" in script
assert "onAuthStateChange" in script and "getSession" in script
assert "rpc('admin_" not in script and ".insert(" not in script and ".update(" not in script and ".delete(" not in script
assert "courier_zone_groups" not in script, "Supervisor UI must not query group tables directly."
assert "admin_set_courier_zone_group" not in script, "Supervisor UI must not expose admin mutations."
assert "supervisor_list_my_courier_attendance_alerts" in script
assert "supervisor_ack_courier_attendance_alert" in script
assert "data-supervisor-alert-ack" in script

node = shutil.which("node")
assert node, "Node.js is required for JavaScript syntax validation."
with tempfile.NamedTemporaryFile("w", suffix=".js", encoding="utf-8", delete=False) as handle:
    handle.write(script)
    path = handle.name
try:
    result = subprocess.run([node, "--check", path], capture_output=True, text=True)
    assert result.returncode == 0, result.stderr or result.stdout
finally:
    Path(path).unlink(missing_ok=True)

print("Supervisor attendance UI, access gating, and JavaScript syntax checks passed.")
