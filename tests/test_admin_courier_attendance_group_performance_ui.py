import re
from pathlib import Path

HTML = Path("admin.html").read_text(encoding="utf-8")

assert 'id="adminCourierGroupPerformance"' in HTML
start = HTML.find("async function loadCourierAttendanceAlertOversight()")
end = HTML.find("async function loadCourierAttendanceTrendReport()", start + 1)
assert start >= 0 and end > start, "Admin attendance oversight loader is missing."
script = HTML[start:end]

assert "admin_list_courier_supervisor_attendance_alerts" in script
assert "const groupHost=byId('adminCourierGroupPerformance')" in script
assert "const groupId=x.group_id||'unassigned',supervisorId=x.supervisor_user_id||'unassigned'" in script
assert "const key=groupId+'::'+supervisorId" in script, "Group metrics must remain distinct across supervisor reassignment."
assert "x.group_name||'مجموعة غير معروفة'" in script
assert "x.supervisor_display_name||'مشرف غير محدد'" in script
assert "x.acknowledged_at" in script and "x.admin_escalated_at" in script
assert "ackRate=x.total?Math.round(x.acked/x.total*100):0" in script
assert "escalationRate=x.total?Math.round(x.escalated/x.total*100):0" in script
assert "escHtml(groupLabel)" in script and "escHtml(x.supervisor)" in script
assert "adminCourierGroupShiftStartForm" in HTML
assert "adminCourierGroupSupervisorSave" in HTML

print("Admin courier group performance regression checks passed.")
