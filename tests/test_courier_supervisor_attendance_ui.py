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
assert parser.ids.count("courier-supervisor-attendance") == 1
assert parser.ids.count("courierSupervisorWorkDate") == 1
assert parser.ids.count("courierSupervisorAttendanceRefresh") == 1
assert parser.ids.count("courierSupervisorAttendanceStatus") == 1
assert parser.ids.count("courierSupervisorAttendanceRows") == 1
assert "#courier-supervisor-attendance" in parser.links
assert "supervisor_list_my_courier_group_attendance" in HTML
assert "window.MAAREF_AI_DB" in HTML
match = re.search(
    r'<script id="maaref-courier-supervisor-attendance">(.*?)</script>',
    HTML,
    flags=re.DOTALL,
)
assert match, "Supervisor attendance UI script is missing."
script = match.group(1)
assert "courier_zone_groups" not in script, "Supervisor UI must not query group tables directly."
assert "admin_set_courier_zone_group" not in script, "Supervisor UI must not expose admin mutations."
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

print("Supervisor attendance UI, scoped RPC wiring, and JavaScript syntax checks passed.")
