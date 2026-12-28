import re
from pathlib import Path

HTML = Path("admin.html").read_text(encoding="utf-8")

required = {
    "adminCourierAttendanceAlertMetrics",
    "adminCourierSupervisorPerformance",
    "adminCourierAttendanceAlertDate",
    "adminCourierAttendanceAlertAckFilter",
}
for element_id in required:
    assert f'id="{element_id}"' in HTML, f"Missing admin attendance element: {element_id}"

match = re.search(
    r"async function loadCourierAttendanceAlertOversight\(\)\s*\{(.*?)\n\}\nbyId\('adminCourierAttendanceAlertsRefresh'\)",
    HTML,
    re.S,
)
assert match, "Admin attendance oversight loader is missing."
script = match.group(1)

assert "admin_list_courier_supervisor_attendance_alerts" in script
assert "p_work_date:dateValue" in script
assert "p_acknowledged:ackValue===''?null:ackValue==='true'" in script
assert "new Map()" in script, "Supervisor metrics must aggregate by supervisor identity."
assert "x.supervisor_user_id" in script
assert "x.acknowledged_at" in script
assert "x.admin_escalated_at" in script
assert "ackMinutes.reduce" in script, "Average acknowledgement duration must use confirmed alerts."
assert "x.acked/x.total*100" in script, "Acknowledgement rate must use total alerts as denominator."
assert "x.escalated/x.total*100" in script, "Escalation rate must use total alerts as denominator."
assert "Number.isFinite(minutes)&&minutes>=0" in script, "Invalid or negative durations must be excluded."
assert "لا تمثل حكمًا نهائيًا على الأداء" in HTML
assert "adminCourierGroupShiftStartForm" in HTML, "Existing group shift-start controls must remain present."
assert "adminCourierGroupSupervisorSave" in HTML, "Existing group supervisor controls must remain present."

print("Admin attendance oversight and supervisor response-metric regression checks passed.")
