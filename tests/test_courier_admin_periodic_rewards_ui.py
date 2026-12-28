import shutil
import subprocess
import tempfile
from pathlib import Path

admin = Path("admin.html").read_text(encoding="utf-8")
courier = Path("courier.html").read_text(encoding="utf-8")
admin_js = Path("courier-rewards-admin.js").read_text(encoding="utf-8")
courier_js = Path("courier-rewards-courier.js").read_text(encoding="utf-8")

for item in (
    'id="adminCourierRewardsPanel"',
    'id="adminCourierRewardCampaignForm"',
    'id="adminCourierRewardGroup"',
    'id="adminCourierRewardStart"',
    'id="adminCourierRewardEnd"',
    'id="adminCourierRewardAmount"',
    'id="adminCourierRewardDeliveries"',
    'id="adminCourierRewardAttendance"',
    'courier-rewards-admin.js',
):
    assert item in admin, f"Admin rewards UI is missing {item}"

for rpc in (
    "admin_list_courier_reward_groups",
    "admin_create_courier_reward_campaign",
    "admin_generate_courier_reward_awards",
    "admin_list_courier_reward_campaigns",
    "admin_list_courier_reward_awards",
    "admin_review_courier_reward_award",
):
    assert rpc in admin_js, f"Admin rewards UI is missing RPC {rpc}"

assert 'id="courierAdminRewards"' in courier, "Courier rewards list is missing."
assert "courier-rewards-courier.js" in courier, "Courier rewards script is not loaded."
assert "get_my_courier_admin_rewards" in courier_js, "Courier self-read rewards RPC is not wired."
assert "loadAdminCourierRewards" in courier, "Courier task refresh does not refresh admin rewards."

node = shutil.which("node")
assert node, "Node.js is required for JavaScript syntax validation."
for source in (admin_js, courier_js):
    with tempfile.NamedTemporaryFile("w", suffix=".js", encoding="utf-8", delete=False) as handle:
        handle.write(source)
        path = handle.name
    try:
        result = subprocess.run([node, "--check", path], capture_output=True, text=True)
        assert result.returncode == 0, result.stderr or result.stdout
    finally:
        Path(path).unlink(missing_ok=True)

print("Admin-managed periodic courier rewards UI checks passed.")
