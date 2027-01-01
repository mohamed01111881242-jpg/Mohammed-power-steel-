# Unresolved production migration inventory — 2027-01-01

Read-only inventory generated from the live Supabase migration ledger and the release-work branch. This is an audit list, not an instruction to replay, rename, repair, or apply any migration.

Production project: `al-maaref-platform` (`llkxjglbxxsrhagjfhqx`).
Branch: `feature/maaref-takata-experience-20261231`.

## Counts

- Production ledger versions: **420**
- Branch SQL migration files: **341**
- Exact version overlap: **237**
- Production versions missing from branch: **183**
- Branch-only migration files: **104**
- Missing production versions with a same-name branch candidate: **19**
- Missing production versions with no same-name branch candidate: **164**

The same-name candidate list is not proof of SQL equivalence. Two same-name migrations were deliberately kept at later branch timestamps because branch-only prerequisite migrations change their expected function definitions:
- `harden_temp_courier_and_bus_wallet_rpc_search_path` — retained after `restore_temp_courier_tracking_and_booking_actions`.
- `allow_couriers_to_link_assigned_deliveries_to_support` — retained after the branch's support-case RPC changes.

## Production versions missing from the branch

| Production version | Production migration name | Same-name branch candidate |
|---|---|---|
| 20261127172551 | `tighten_function_permissions` | — |
| 20261127174258 | `offer_decision_workflow` | `20261127194500_offer_decision_workflow.sql` |
| 20261127214952 | `add_restaurants_and_delivery_accounts` | — |
| 20261127215046 | `restaurant_menus_and_delivery_coverage` | — |
| 20261129085146 | `qafla_foundation` | — |
| 20261129085215 | `qafla_security_integrity_hardening` | — |
| 20261129085221 | `qafla_default_tenant_settings` | — |
| 20261129085237 | `qafla_policy_and_index_tuning` | — |
| 20261129175738 | `add_qafla_ai_governance` | — |
| 20261130075527 | `qafla_order_items_atomic_rpc` | — |
| 20261130075535 | `qafla_inbox_security_and_ai_indexes` | — |
| 20261130075756 | `qafla_ai_approval_execution_tracking` | — |
| 20261130080447 | `qafla_inbox_realtime_publication` | — |
| 20261130080630 | `qafla_expose_schema_data_api` | — |
| 20261201195500 | `restrict_delivery_price_calculation_to_service_role` | — |
| 20261201203338 | `restaurant_external_delivery_dispatch` | `20261202060000_restaurant_external_delivery_dispatch.sql` |
| 20261201211305 | `extend_provider_matching_to_service_areas` | — |
| 20261201211327 | `guard_empty_city_in_provider_matching` | — |
| 20261202082208 | `create_marketplace_promotions` | — |
| 20261202082358 | `add_marketplace_promotion_moderation_policy` | — |
| 20261202082429 | `add_marketplace_promotion_admin_read_policy` | — |
| 20261202161256 | `protect_product_moderation_and_allow_org_edits` | — |
| 20261202185317 | `add_secure_product_image_uploads` | — |
| 20261202230442 | `platform_staff_permissions` | `20261203020000_platform_staff_permissions.sql` |
| 20261202231438 | `guard_notification_dispatch_secret` | `20261203050000_guard_notification_dispatch_secret.sql` |
| 20261203110107 | `owner_organization_control_center` | — |
| 20261203114004 | `delivery_courier_application_profile_fields` | — |
| 20261203114040 | `retire_direct_courier_email_add` | — |
| 20261203114238 | `include_all_non_customer_organizations_in_job_market` | — |
| 20261203114324 | `secure_legacy_payout_function` | — |
| 20261203122240 | `fix_membership_code_crypto_schema` | — |
| 20261203122708 | `enforce_suspended_courier_availability` | — |
| 20261203131716 | `normalize_delivery_request_city_matching` | — |
| 20261203132549 | `delivery_company_30m_reassignment_and_90m_expiry` | — |
| 20261203132745 | `restrict_delivery_timer_worker_execution` | — |
| 20261203132938 | `refine_delivery_timeout_notifications` | — |
| 20261203232135 | `prevent_company_and_platform_courier_overlap` | — |
| 20261203232239 | `secure_platform_courier_data_and_route` | — |
| 20261203232455 | `prioritize_company_fallback_before_free_courier` | — |
| 20261203232641 | `include_free_courier_leave_in_shift_eligibility` | — |
| 20261203232649 | `allow_free_courier_active_task_after_shift` | — |
| 20261203232728 | `prevent_simultaneous_company_and_free_courier` | — |
| 20261203232908 | `limit_free_courier_pending_offers` | — |
| 20261203232914 | `keep_location_for_pending_free_offer` | — |
| 20261203232950 | `admin_monitor_free_courier_assignments` | — |
| 20261203233020 | `count_offered_free_courier_tasks_in_admin` | — |
| 20261203233053 | `require_complete_parcel_route_before_free_dispatch` | — |
| 20261203233143 | `exclude_pending_entries_from_available_wallet_balance` | — |
| 20261203233207 | `require_approved_free_courier_for_shift` | — |
| 20261203233231 | `serialize_free_courier_payout_requests` | — |
| 20261203233317 | `allow_active_task_tracking_during_suspension` | — |
| 20261203233408 | `complete_request_after_free_courier_delivery` | — |
| 20261203233423 | `protect_accepted_free_courier_assignment` | — |
| 20261203233444 | `isolate_free_dispatch_lane_from_company_offers` | — |
| 20261203233452 | `advance_expired_free_courier_offers` | — |
| 20261203233518 | `sync_parcel_destination_city_for_free_courier_matching` | — |
| 20261204002037 | `maaref_temp_courier_attendance_guardrails` | — |
| 20261204002635 | `maaref_temp_courier_daily_shift_consistency` | — |
| 20261204002803 | `maaref_temp_courier_booking_duration_validation` | — |
| 20261204002834 | `maaref_temp_courier_attendance_daily_v2` | — |
| 20261204002901 | `secure_temp_courier_individual_requester_checks` | — |
| 20261204003024 | `maaref_temp_courier_work_log_history` | — |
| 20261204003210 | `temp_courier_source_precedence_company_membership` | — |
| 20261204004259 | `provision_company_courier_profile_on_acceptance` | — |
| 20261204004538 | `temp_courier_duration_consistency_constraint` | — |
| 20261204004735 | `temp_courier_service_area_filter_and_application_alerts` | — |
| 20261204004822 | `temp_courier_booking_notifications_by_service_area` | — |
| 20261204055247 | `create_platform_ad_campaigns` | — |
| 20261204055542 | `harden_platform_ad_event_rpc` | — |
| 20261204095623 | `admin_courier_control_center_tracking` | `20261204114500_admin_courier_control_center_tracking.sql` |
| 20261205213802 | `fix_shared_courier_location_history_trigger` | `20261205220000_fix_shared_courier_location_history_trigger.sql` |
| 20261205235650 | `courier_support_chat_reliability_and_notifications` | `20261206030001_courier_support_chat_reliability_and_notifications.sql` |
| 20261206022010 | `enforce_scoped_bus_and_city_staff_permissions` | — |
| 20261206023859 | `add_role_aware_supervisor_app_access` | — |
| 20261206024308 | `enforce_staff_support_and_safety_permissions` | — |
| 20261206024334 | `allow_courier_staff_read_tools` | — |
| 20261206024614 | `enable_realtime_staff_support_chat` | — |
| 20261206090859 | `enforce_courier_and_finance_staff_permissions` | — |
| 20261206090920 | `audit_courier_staff_management_changes` | — |
| 20261206091055 | `restrict_courier_wallet_details_to_finance_staff` | — |
| 20261206091221 | `add_delivery_supervisor_operations_tools` | — |
| 20261206091433 | `expand_allowed_platform_staff_permissions` | — |
| 20261206091553 | `add_finance_supervisor_dashboard` | — |
| 20261206091748 | `add_subscription_and_operations_report_tools` | — |
| 20261206091828 | `add_finance_scoped_wallet_recipient_lookup` | — |
| 20261206091925 | `audit_courier_roster_zone_and_shift_changes` | — |
| 20261206092219 | `add_bus_passenger_dropoff_and_arrival_alerts` | — |
| 20261206092319 | `fix_bus_waitlist_destination_distance_validation` | — |
| 20261206094113 | `secure_waitlist_helper_and_guard_boarding_close` | — |
| 20261206101252 | `bus_trip_commission_rate_snapshot` | — |
| 20261206101914 | `bus_admin_driver_levels_overview` | — |
| 20261206121252 | `restrict_anon_access_to_admin_security_definer_rpcs` | — |
| 20261206121630 | `propose_negotiated_agreement_rpc` | — |
| 20261206121653 | `harden_propose_negotiated_agreement_validation` | — |
| 20261206135357 | `harden_temp_courier_booking_list_search_path` | — |
| 20261206135450 | `harden_platform_admin_and_temp_courier_rpc_search_paths` | — |
| 20261206135543 | `harden_temp_courier_sos_rpc_search_path` | — |
| 20261206140145 | `allow_support_read_staff_to_open_courier_support_chat` | — |
| 20261206140643 | `snapshot_missing_frontend_rpc_definitions` | — |
| 20261212145728 | `admin_dashboard_select_policies` | — |
| 20261212152517 | `revoke_direct_access_to_platform_admins` | — |
| 20261212170605 | `extend_request_timeline_business_delivery_events` | `20261212190000_extend_request_timeline_business_delivery_events.sql` |
| 20261212204342 | `restaurant_requests_courier_only_when_ready` | — |
| 20261212204829 | `restaurant_food_order_handoff_and_linked_dispatch` | — |
| 20261212205015 | `food_order_delivery_city_for_checkout` | — |
| 20261213000658 | `restrict_anonymous_public_table_column_access` | — |
| 20261213000723 | `revoke_anonymous_public_schema_write_privileges` | — |
| 20261213000827 | `restrict_direct_courier_shift_helper_execution` | — |
| 20261213040152 | `restrict_anonymous_access_to_private_authorization_helpers` | — |
| 20261213040204 | `grant_authenticated_conversation_access_helper` | — |
| 20261213040401 | `remove_anonymous_usage_of_private_schema` | — |
| 20261213040417 | `revoke_explicit_anonymous_private_schema_usage` | — |
| 20261213123301 | `allow_delivery_handoff_to_individual_requester` | `20261213143000_allow_delivery_handoff_to_individual_requester.sql` |
| 20261213125007 | `harden_temp_courier_and_bus_wallet_rpc_search_path` | `20261213141000_harden_temp_courier_and_bus_wallet_rpc_search_path.sql` |
| 20261213143836 | `targeted_restaurant_order_matching` | — |
| 20261213145025 | `restrict_direct_execution_of_trigger_helpers` | — |
| 20261213151504 | `20261213150900_fix_restaurant_delivery_partner_handoff` | — |
| 20261213154817 | `enforce_gps_verified_delivery_pickup` | `20261213151300_enforce_gps_verified_delivery_pickup.sql` |
| 20261213154851 | `enforce_customer_geofence_on_handoff_proof` | `20261213151500_enforce_customer_geofence_on_handoff_proof.sql` |
| 20261213155018 | `enforce_gps_verified_platform_delivery_pickup` | — |
| 20261213155517 | `require_accurate_restaurant_pickup_gps` | `20261213151600_require_accurate_restaurant_pickup_gps.sql` |
| 20261213155651 | `fix_delivery_handoff_customer_identity` | `20261213151700_fix_delivery_handoff_customer_identity.sql` |
| 20261213155824 | `reject_missing_delivery_gps_coordinates` | `20261213151800_reject_missing_delivery_gps_coordinates.sql` |
| 20261213155922 | `keep_customer_dropoff_details_private_for_restaurants` | `20261213151900_keep_customer_dropoff_details_private_for_restaurants.sql` |
| 20261213162334 | `require_accurate_gps_at_delivery_proof` | `20261213152100_require_accurate_gps_at_delivery_proof.sql` |
| 20261213164259 | `20261213170000_unified_support_ticketing_and_assignment` | — |
| 20261213164425 | `20261213170500_support_agent_directory_and_reply_guard` | — |
| 20261213164855 | `20261213171000_allow_support_agents_to_view_team_directory` | — |
| 20261213164921 | `20261213171500_auto_route_support_cases_to_least_loaded_agent` | — |
| 20261213165009 | `20261213172000_hide_unassigned_cases_from_agents` | — |
| 20261213165055 | `20261213172500_route_support_to_platform_admin_when_no_agents` | — |
| 20261213165214 | `20261213173000_support_departments_sla_and_escalation` | — |
| 20261213165236 | `20261213173500_support_assignment_history_and_quality_metrics` | — |
| 20261213165406 | `20261213174000_use_supported_notification_category_for_support` | — |
| 20261213165420 | `20261213174100_fix_support_case_notification_category` | — |
| 20261213165526 | `20261213174500_schedule_support_sla_escalation` | — |
| 20261213165609 | `20261213175000_treat_support_manage_as_read_permission` | — |
| 20261213165731 | `20261213175500_route_support_only_to_authorized_platform_owner` | — |
| 20261213170030 | `20261213180000_notify_requesters_and_agents_of_support_replies` | — |
| 20261213170246 | `20261213181000_distinguish_support_agents_from_platform_owner` | — |
| 20261213171220 | `20261213183000_link_support_cases_to_authorized_orders` | — |
| 20261213171357 | `20261213183200_show_linked_order_in_support_console` | — |
| 20261213171451 | `20261213183300_allow_couriers_to_link_assigned_deliveries_to_support` | — |
| 20261213174358 | `add_maaref_exchange_growth_goals` | `20261213194500_add_maaref_exchange_growth_goals.sql` |
| 20261213174439 | `refine_maaref_exchange_goal_progress` | `20261213195000_refine_maaref_exchange_goal_progress.sql` |
| 20261214011431 | `create_maaref_ambassador_program` | — |
| 20261214011551 | `secure_ambassador_referral_capture` | — |
| 20261214011624 | `restrict_ambassador_tables_to_authenticated` | — |
| 20261214060358 | `bus_sequential_driver_acceptance_and_auto_capacity` | — |
| 20261214060436 | `bus_driver_offer_actions_and_timeout_worker` | — |
| 20261214060614 | `bus_dispatch_driver_confirmation_overrides_estimated_capacity` | — |
| 20261214062144 | `bus_dispatch_preserve_fare_rule_and_fee` | — |
| 20261214074753 | `courier_geo_monitoring_and_alerts` | — |
| 20261214074907 | `schedule_courier_connection_watch` | — |
| 20261214082629 | `admin_notification_center` | — |
| 20261214082720 | `notification_batch_isolation` | — |
| 20261214082729 | `fix_notification_recipient_search` | — |
| 20261214082805 | `restrict_admin_notification_links` | — |
| 20261214082825 | `use_supported_admin_notification_category` | — |
| 20261214082914 | `admin_notification_history` | — |
| 20261214102719 | `restaurant_customer_progress_and_dashboard_metrics` | — |
| 20261214102734 | `require_accepted_restaurant_order_for_customer_progress` | — |
| 20261214102845 | `include_restaurant_reference_in_customer_order_progress` | — |
| 20261214124844 | `add_food_order_stage_sla_monitor` | — |
| 20261214144312 | `provider_reward_points_wallet_v1` | — |
| 20261214145202 | `repair_restaurant_delivery_partner_dispatch_v1` | — |
| 20261214145223 | `restaurant_delivery_company_partner_options_v1` | — |
| 20261214145539 | `admin_restaurant_delivery_dispatch_control_v1` | — |
| 20261214145948 | `restaurant_delivery_partner_first_dispatch_v2` | — |
| 20261214150001 | `restaurant_partner_reject_fallback_dispatch_v1` | — |
| 20261214150021 | `restaurant_delivery_status_company_partner_visibility_v1` | — |
| 20261214150114 | `admin_restaurant_delivery_partner_monitor_v1` | — |
| 20261214150232 | `restaurant_partner_coverage_state_precision_v1` | — |
| 20261214170916 | `deduplicate_restaurant_partner_dispatch_trigger_v1` | — |
| 20261214171030 | `restaurant_delivery_status_include_company_partners_v1` | — |
| 20261214171346 | `reopen_cancelled_restaurant_delivery_task_v1` | — |
| 20261214224709 | `free_courier_first_sequential_dispatch_and_response_score` | — |
| 20261214224753 | `enforce_free_courier_priority_before_company_acceptance` | — |
| 20261214224816 | `score_courier_response_time_on_acceptance` | — |
| 20261214224851 | `score_all_courier_response_decisions_by_time` | — |
| 20261225181048 | `restrict_anon_admin_notification_rpcs_20261225` | — |
| 20261229155509 | `auto_close_bus_trips_after_90_minutes` | — |
| 20261229222514 | `courier_start_reminder_30_minutes` | — |

## Branch-only migration files

These files have version IDs absent from the live production ledger. Each requires dependency, idempotency, security, and functional review before any promotion.

| Branch version | Migration name | File |
|---|---|---|
| 20261127190000 | `cloud_marketplace_onboarding_and_matching` | `20261127190000_cloud_marketplace_onboarding_and_matching.sql` |
| 20261127194500 | `offer_decision_workflow` | `20261127194500_offer_decision_workflow.sql` |
| 20261130123000 | `lock_offer_updates_behind_decision_rpc` | `20261130123000_lock_offer_updates_behind_decision_rpc.sql` |
| 20261130130000 | `enable_restaurant_and_delivery_sectors` | `20261130130000_enable_restaurant_and_delivery_sectors.sql` |
| 20261130150000 | `secure_service_request_completion` | `20261130150000_secure_service_request_completion.sql` |
| 20261130170000 | `secure_agreement_proposal` | `20261130170000_secure_agreement_proposal.sql` |
| 20261130180000 | `restaurant_menu_and_delivery_areas` | `20261130180000_restaurant_menu_and_delivery_areas.sql` |
| 20261201090000 | `sector_aware_provider_matching` | `20261201090000_sector_aware_provider_matching.sql` |
| 20261201120000 | `disable_legacy_paid_trial` | `20261201120000_disable_legacy_paid_trial.sql` |
| 20261201280000 | `dispatch_respects_work_schedules` | `20261201280000_dispatch_respects_work_schedules.sql` |
| 20261202060000 | `restaurant_external_delivery_dispatch` | `20261202060000_restaurant_external_delivery_dispatch.sql` |
| 20261203010000 | `admin_organization_moderation_and_audit` | `20261203010000_admin_organization_moderation_and_audit.sql` |
| 20261203020000 | `platform_staff_permissions` | `20261203020000_platform_staff_permissions.sql` |
| 20261203050000 | `guard_notification_dispatch_secret` | `20261203050000_guard_notification_dispatch_secret.sql` |
| 20261204001918 | `open_temp_courier_dispute_external_rpc` | `20261204001918_open_temp_courier_dispute_external_rpc.sql` |
| 20261204003299 | `temp_courier_settlements_schema` | `20261204003299_temp_courier_settlements_schema.sql` |
| 20261204114500 | `admin_courier_control_center_tracking` | `20261204114500_admin_courier_control_center_tracking.sql` |
| 20261205220000 | `fix_shared_courier_location_history_trigger` | `20261205220000_fix_shared_courier_location_history_trigger.sql` |
| 20261206010000 | `courier_private_handoff_proofs` | `20261206010000_courier_private_handoff_proofs.sql` |
| 20261206013000 | `courier_support_center` | `20261206013000_courier_support_center.sql` |
| 20261206020000 | `courier_sos_alerts` | `20261206020000_courier_sos_alerts.sql` |
| 20261206023000 | `courier_delivery_ratings` | `20261206023000_courier_delivery_ratings.sql` |
| 20261206030000 | `courier_demand_insights` | `20261206030000_courier_demand_insights.sql` |
| 20261206030001 | `courier_support_chat_reliability_and_notifications` | `20261206030001_courier_support_chat_reliability_and_notifications.sql` |
| 20261206033000 | `courier_per_order_earnings` | `20261206033000_courier_per_order_earnings.sql` |
| 20261206040000 | `courier_shift_requests` | `20261206040000_courier_shift_requests.sql` |
| 20261206041000 | `apply_courier_shift_requests_to_availability` | `20261206041000_apply_courier_shift_requests_to_availability.sql` |
| 20261206050000 | `restrict_courier_location_trigger_function` | `20261206050000_restrict_courier_location_trigger_function.sql` |
| 20261212180000 | `service_request_timeline_audit` | `20261212180000_service_request_timeline_audit.sql` |
| 20261212190000 | `extend_request_timeline_business_delivery_events` | `20261212190000_extend_request_timeline_business_delivery_events.sql` |
| 20261213115230 | `make_my_courier_reliability_invoker` | `20261213115230_make_my_courier_reliability_invoker.sql` |
| 20261213115315 | `make_my_courier_campaign_progress_invoker` | `20261213115315_make_my_courier_campaign_progress_invoker.sql` |
| 20261213115420 | `make_my_delivery_company_applications_invoker` | `20261213115420_make_my_delivery_company_applications_invoker.sql` |
| 20261213140950 | `restore_temp_courier_tracking_and_booking_actions` | `20261213140950_restore_temp_courier_tracking_and_booking_actions.sql` |
| 20261213141000 | `harden_temp_courier_and_bus_wallet_rpc_search_path` | `20261213141000_harden_temp_courier_and_bus_wallet_rpc_search_path.sql` |
| 20261213143000 | `allow_delivery_handoff_to_individual_requester` | `20261213143000_allow_delivery_handoff_to_individual_requester.sql` |
| 20261213150398 | `admin_reports_and_courier_reads` | `20261213150398_admin_reports_and_courier_reads.sql` |
| 20261213150900 | `fix_restaurant_delivery_partner_handoff` | `20261213150900_fix_restaurant_delivery_partner_handoff.sql` |
| 20261213151300 | `enforce_gps_verified_delivery_pickup` | `20261213151300_enforce_gps_verified_delivery_pickup.sql` |
| 20261213151400 | `enforce_gps_verified_platform_pickup` | `20261213151400_enforce_gps_verified_platform_pickup.sql` |
| 20261213151500 | `enforce_customer_geofence_on_handoff_proof` | `20261213151500_enforce_customer_geofence_on_handoff_proof.sql` |
| 20261213151600 | `require_accurate_restaurant_pickup_gps` | `20261213151600_require_accurate_restaurant_pickup_gps.sql` |
| 20261213151700 | `fix_delivery_handoff_customer_identity` | `20261213151700_fix_delivery_handoff_customer_identity.sql` |
| 20261213151800 | `reject_missing_delivery_gps_coordinates` | `20261213151800_reject_missing_delivery_gps_coordinates.sql` |
| 20261213151900 | `keep_customer_dropoff_details_private_for_restaurants` | `20261213151900_keep_customer_dropoff_details_private_for_restaurants.sql` |
| 20261213152100 | `require_accurate_gps_at_delivery_proof` | `20261213152100_require_accurate_gps_at_delivery_proof.sql` |
| 20261213170000 | `unified_support_ticketing_and_assignment` | `20261213170000_unified_support_ticketing_and_assignment.sql` |
| 20261213180000 | `notify_requesters_and_agents_of_support_replies` | `20261213180000_notify_requesters_and_agents_of_support_replies.sql` |
| 20261213183000 | `link_support_cases_to_authorized_orders` | `20261213183000_link_support_cases_to_authorized_orders.sql` |
| 20261213183200 | `show_linked_order_in_support_console` | `20261213183200_show_linked_order_in_support_console.sql` |
| 20261213183300 | `allow_couriers_to_link_assigned_deliveries_to_support` | `20261213183300_allow_couriers_to_link_assigned_deliveries_to_support.sql` |
| 20261213194500 | `add_maaref_exchange_growth_goals` | `20261213194500_add_maaref_exchange_growth_goals.sql` |
| 20261213195000 | `refine_maaref_exchange_goal_progress` | `20261213195000_refine_maaref_exchange_goal_progress.sql` |
| 20261216153000 | `bus_recurring_commute_foundation` | `20261216153000_bus_recurring_commute_foundation.sql` |
| 20261216154500 | `bus_commute_schedule_rpcs` | `20261216154500_bus_commute_schedule_rpcs.sql` |
| 20261216160000 | `bus_commute_driver_allocation_response` | `20261216160000_bus_commute_driver_allocation_response.sql` |
| 20261216161000 | `bus_commute_group_requests_and_offers` | `20261216161000_bus_commute_group_requests_and_offers.sql` |
| 20261217034300 | `ambassador_referral_tables` | `20261217034300_ambassador_referral_tables.sql` |
| 20261226002500 | `add_dropoff_city_to_private_handoff_details` | `20261226002500_add_dropoff_city_to_private_handoff_details.sql` |
| 20261226003200 | `enforce_restaurant_partner_priority_in_response_rpc` | `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql` |
| 20261226010000 | `restaurant_delivery_partner_three_minute_sla` | `20261226010000_restaurant_delivery_partner_three_minute_sla.sql` |
| 20261226020000 | `serialize_restaurant_delivery_partner_responses` | `20261226020000_serialize_restaurant_delivery_partner_responses.sql` |
| 20261226190000 | `guard_membership_role_identity_updates` | `20261226190000_guard_membership_role_identity_updates.sql` |
| 20261230140000 | `enable_delegated_support_staff_permissions` | `20261230140000_enable_delegated_support_staff_permissions.sql` |
| 20261230153000 | `revalidate_support_agent_permissions` | `20261230153000_revalidate_support_agent_permissions.sql` |
| 20261230160000 | `enforce_support_department_scope` | `20261230160000_enforce_support_department_scope.sql` |
| 20261230170000 | `make_platform_admin_audit_log_append_only` | `20261230170000_make_platform_admin_audit_log_append_only.sql` |
| 20261230180000 | `audit_support_case_assignment_changes` | `20261230180000_audit_support_case_assignment_changes.sql` |
| 20261230190000 | `universal_courier_approval_and_private_documents` | `20261230190000_universal_courier_approval_and_private_documents.sql` |
| 20261230200000 | `normalize_support_case_sla_deadlines` | `20261230200000_normalize_support_case_sla_deadlines.sql` |
| 20261230210000 | `admin_managed_support_sla_policies` | `20261230210000_admin_managed_support_sla_policies.sql` |
| 20261230220000 | `support_queue_sla_status_rpc` | `20261230220000_support_queue_sla_status_rpc.sql` |
| 20261230230000 | `pause_resume_support_case_sla` | `20261230230000_pause_resume_support_case_sla.sql` |
| 20261230231000 | `include_paused_sla_in_queue_status` | `20261230231000_include_paused_sla_in_queue_status.sql` |
| 20261230232000 | `support_wait_time_analytics` | `20261230232000_support_wait_time_analytics.sql` |
| 20261230233000 | `reapply_support_department_scope_to_sla_queue` | `20261230233000_reapply_support_department_scope_to_sla_queue.sql` |
| 20261230234000 | `preserve_new_support_sla_deadline_when_pausing` | `20261230234000_preserve_new_support_sla_deadline_when_pausing.sql` |
| 20261230234100 | `restrict_platform_user_directory_to_owner` | `20261230234100_restrict_platform_user_directory_to_owner.sql` |
| 20261230235000 | `restrict_courier_shift_admin_rpcs_to_owner` | `20261230235000_restrict_courier_shift_admin_rpcs_to_owner.sql` |
| 20261230235900 | `restrict_courier_schedule_visibility_to_owner` | `20261230235900_restrict_courier_schedule_visibility_to_owner.sql` |
| 20261230235930 | `scope_support_roster_and_case_context` | `20261230235930_scope_support_roster_and_case_context.sql` |
| 20261230235940 | `harden_company_courier_approval_scope` | `20261230235940_harden_company_courier_approval_scope.sql` |
| 20261230235950 | `add_courier_document_review_workflow` | `20261230235950_add_courier_document_review_workflow.sql` |
| 20261230235960 | `enforce_all_courier_approval_states` | `20261230235960_enforce_all_courier_approval_states.sql` |
| 20261230235970 | `hide_unapproved_courier_offers` | `20261230235970_hide_unapproved_courier_offers.sql` |
| 20261231180000 | `maaref_food_order_domain_foundation` | `20261231180000_maaref_food_order_domain_foundation.sql` |
| 20261231190000 | `maaref_customer_live_delivery_tracking` | `20261231190000_maaref_customer_live_delivery_tracking.sql` |
| 20261231200000 | `maaref_platform_courier_weekly_schedule_api` | `20261231200000_maaref_platform_courier_weekly_schedule_api.sql` |
| 20261231210000 | `maaref_food_order_ready_dispatch_atomic` | `20261231210000_maaref_food_order_ready_dispatch_atomic.sql` |
| 20261231220000 | `maaref_food_order_delivery_quote_approval` | `20261231220000_maaref_food_order_delivery_quote_approval.sql` |
| 20270101090000 | `atomic_delivery_route_quote_persistence` | `20270101090000_atomic_delivery_route_quote_persistence.sql` |
| 20270101100000 | `prevent_overlapping_courier_shift_approvals` | `20270101100000_prevent_overlapping_courier_shift_approvals.sql` |
| 20270101110000 | `courier_income_forecast_and_payout_lock` | `20270101110000_courier_income_forecast_and_payout_lock.sql` |
| 20270101120000 | `maaref_platform_deals_and_restaurant_participation` | `20270101120000_maaref_platform_deals_and_restaurant_participation.sql` |
| 20270101130000 | `maaref_wholesale_deal_buyer_orders` | `20270101130000_maaref_wholesale_deal_buyer_orders.sql` |
| 20270101133000 | `maaref_wholesale_deal_direct_sales` | `20270101133000_maaref_wholesale_deal_direct_sales.sql` |
| 20270101140000 | `courier_route_batch_lifecycle` | `20270101140000_courier_route_batch_lifecycle.sql` |
| 20270101145000 | `platform_courier_route_read_rpc` | `20270101145000_platform_courier_route_read_rpc.sql` |
| 20270101150000 | `customer_marketplace_product_favorites` | `20270101150000_customer_marketplace_product_favorites.sql` |
| 20270101160000 | `harden_courier_sos_lifecycle` | `20270101160000_harden_courier_sos_lifecycle.sql` |
| 20270101170000 | `courier_wallet_disputes_and_lock_hardening` | `20270101170000_courier_wallet_disputes_and_lock_hardening.sql` |
| 20270101180000 | `platform_courier_wallet_disputes` | `20270101180000_platform_courier_wallet_disputes.sql` |
| 20270101190000 | `maaref_deal_terms_and_delivery_linkage` | `20270101190000_maaref_deal_terms_and_delivery_linkage.sql` |
| 20270101200000 | `commercial_require_branch_management_permission` | `20270101200000_commercial_require_branch_management_permission.sql` |

## Safety rule

Do not use `migration repair`, placeholders, no-op migrations, or blind renames to force the counts to match. Recover exact hosted SQL where provenance is proven; preserve branch-only work as forward migrations only after dependency and replay tests establish the correct order. No production DDL/DML or migration push was performed for this inventory.
