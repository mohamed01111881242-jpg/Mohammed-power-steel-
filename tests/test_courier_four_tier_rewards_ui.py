from pathlib import Path

admin = Path("admin.html").read_text(encoding="utf-8")
admin_js = Path("courier-rewards-admin.js").read_text(encoding="utf-8")
courier_js = Path("courier-rewards-courier.js").read_text(encoding="utf-8")
courier_html = Path("courier.html").read_text(encoding="utf-8")
migration = Path("supabase/migrations/20261228250000_courier_reward_four_tiers.sql").read_text(encoding="utf-8")

for tier in range(1, 5):
    assert f'id="adminCourierRewardTier{tier}"' in admin
    assert f'id="adminCourierRewardTier{tier}Score"' in admin
for field in (
    "adminCourierRewardResponseWeight",
    "adminCourierRewardDeliveryWeight",
    "adminCourierRewardVolumeWeight",
    "adminCourierRewardMaxResponse",
    "adminCourierRewardMaxDelivery",
    "adminCourierRewardVolumeTarget",
):
    assert f'id="{field}"' in admin

assert "admin_create_courier_reward_campaign_with_tiers" in admin_js
assert "admin_set_courier_reward_tier_rules" not in admin_js  # tier rules are saved atomically by the wrapper RPC
assert "p_tier_rules" in admin_js
assert "admin_generate_courier_reward_awards" in admin_js
assert "admin_review_courier_reward_award" in admin_js
assert 'id="adminCourierRewardLeaderboard"' in admin
assert "data-reward-rank" in admin_js
assert "get_courier_reward_group_leaderboard" in admin_js
assert "متوسط الاستجابة" in admin_js and "متوسط التوصيل" in admin_js
assert 'id="adminCourierRewardTrendLoad"' in admin
assert 'id="adminCourierRewardTrendRows"' in admin
assert "admin_get_courier_reward_trends" in admin_js
assert "adminCourierRewardTrendFrom" in admin_js and "adminCourierRewardTrendTo" in admin_js
assert "admin_get_courier_reward_trends" in Path("supabase/migrations/20261228270000_courier_reward_historical_trends.sql").read_text(encoding="utf-8")
trend_comparison = Path("supabase/migrations/20261228280000_courier_reward_trend_comparison.sql").read_text(encoding="utf-8")
assert "previous_campaign_name" in trend_comparison
assert "rank_change" in trend_comparison and "score_change" in trend_comparison
assert "deliveries_change" in trend_comparison and "attendance_change" in trend_comparison
assert "lag(r.rank_no)" in trend_comparison and "lag(r.score)" in trend_comparison
assert "p_from-366" in trend_comparison
assert "x.rank_change" in admin_js and "x.score_change" in admin_js
assert "x.deliveries_change" in admin_js and "x.attendance_change" in admin_js
reward_supervisor_notice = Path("supabase/migrations/20261228290000_courier_reward_supervisor_result_notifications.sql").read_text(encoding="utf-8")
assert "courier_reward_results_ready:" in reward_supervisor_notice
assert "private.queue_maaref_notification" in reward_supervisor_notice
assert "courier_reward_results_ready:" in Path("supabase/tests/courier-admin-periodic-rewards-regression.sql").read_text(encoding="utf-8")
assert "الفئة الأولى" in courier_js and "الفئة الرابعة" in courier_js
assert "average_response_seconds" in courier_js
assert "average_delivery_seconds" in courier_js
assert "completed_deliveries" in courier_js
assert 'id="courierAdminRewardCampaigns"' in courier_html
assert "get_my_courier_reward_campaigns" in courier_js
assert "get_my_courier_admin_rewards" in courier_js
assert "get_courier_reward_group_leaderboard" in courier_js
assert "courierRewardLeaderboard" in courier_html
assert "group_total_count" in Path("supabase/migrations/20261228260000_courier_reward_group_leaderboard.sql").read_text(encoding="utf-8")
assert "supervisor_user_id=auth.uid()" in Path("supabase/migrations/20261228260000_courier_reward_group_leaderboard.sql").read_text(encoding="utf-8")
assert "is_current_user" in Path("supabase/migrations/20261228260000_courier_reward_group_leaderboard.sql").read_text(encoding="utf-8")
assert "admin_create_courier_reward_campaign_with_tiers" in admin_js
assert "admin_create_courier_reward_campaign_with_tiers" in migration
assert "admin_set_courier_reward_tier_rules" in migration
assert "response_score" in migration
assert "delivery_score" in migration
assert "volume_score" in migration
assert "unique(campaign_id,courier_user_id)" not in migration  # uniqueness is created in the base migration
assert "unique(campaign_id,courier_user_id)" in Path("supabase/migrations/20261228240000_admin_courier_periodic_rewards.sql").read_text(encoding="utf-8")
print("Courier four-tier reward UI regression checks passed.")
