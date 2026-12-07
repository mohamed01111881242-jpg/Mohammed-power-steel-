# Maaref — تقرير مطابقة ترحيلات قاعدة البيانات
تاريخ التحديث: 7 ديسمبر 2026

## النتيجة الدقيقة — بعد مواءمة أرقام الإصدارات
- ملفات SQL المحلية: **146**
- الإصدارات المسجلة في Supabase الحي: **238**
- تطابق رقم الإصدار والاسم معًا: **121**
- أسماء محلية لا تظهر في سجل Supabase: **25**
- أسماء حية لا توجد محليًا: **117**
- اختلافات بين رقم الإصدار المحلي والحي لنفس الاسم: **0**
- مجموعات التوقيت المكرر: **0**

> تم التحقق من أن محتوى كل ملف من الملفات الـ46 التي أُعيدت تسميتها مطابق تمامًا لنسخته الموجودة على `main`، وأن الاسم الجديد يستخدم رقم الإصدار المسجل في Supabase. التعديل اقتصر على أسماء الملفات في فرع العمل ولم يغير SQL أو قاعدة البيانات. لا تستخدم `db push` حتى تُراجع ملفات الـ25 المحلية غير المسجلة وتُستعاد/تُوثق ملفات الإصدارات الحية الـ117 غير الموجودة محليًا.
## ملفات تم استعادتها أو إعادة مواءمة رقمها
- `20261206121630_propose_negotiated_agreement_rpc.sql`
- `20261206121653_harden_propose_negotiated_agreement_validation.sql`
- `20261206135357_harden_temp_courier_booking_list_search_path.sql`
- `20261206135450_harden_platform_admin_and_temp_courier_rpc_search_paths.sql`
- `20261206135543_harden_temp_courier_sos_rpc_search_path.sql`
- `20261206140145_allow_support_read_staff_to_open_courier_support_chat.sql`
- `20261206140643_snapshot_missing_frontend_rpc_definitions.sql`
- `20261205233013_notify_admins_on_courier_support_replies.sql`
- `20261205235650_courier_support_chat_reliability_and_notifications.sql`
تم استعادة ملفات من فرع `integration/maaref-release` مع استخدام أرقام الإصدارات الفعلية في سجل Supabase. تم التحقق من وجود الوظائف الـ46 الواردة في لقطة RPC الحية، ومن تعريفات التفاوض ودعم المندوب.

## أسماء محلية غير موجودة في سجل Supabase
- `20261127191500 — authenticated_business_directory (20261127191500_authenticated_business_directory.sql)`
- `20261127 — directory_and_profiles (20261127_directory_and_profiles.sql)`
- `20261130123000 — lock_offer_updates_behind_decision_rpc (20261130123000_lock_offer_updates_behind_decision_rpc.sql)`
- `20261130130000 — enable_restaurant_and_delivery_sectors (20261130130000_enable_restaurant_and_delivery_sectors.sql)`
- `20261130150000 — secure_service_request_completion (20261130150000_secure_service_request_completion.sql)`
- `20261130160000 — negotiation_foundation_and_private_messages (20261130160000_negotiation_foundation_and_private_messages.sql)`
- `20261130170000 — secure_agreement_proposal (20261130170000_secure_agreement_proposal.sql)`
- `20261130180000 — restaurant_menu_and_delivery_areas (20261130180000_restaurant_menu_and_delivery_areas.sql)`
- `20261201090000 — sector_aware_provider_matching (20261201090000_sector_aware_provider_matching.sql)`
- `20261201120000 — disable_legacy_paid_trial (20261201120000_disable_legacy_paid_trial.sql)`
- `20261201280000 — dispatch_respects_work_schedules (20261201280000_dispatch_respects_work_schedules.sql)`
- `20261203010000 — admin_organization_moderation_and_audit (20261203010000_admin_organization_moderation_and_audit.sql)`
- `20261203060000 — secure_delivery_pickup_status_and_dispatch_guard (20261203060000_secure_delivery_pickup_status_and_dispatch_guard.sql)`
- `20261206010000 — courier_private_handoff_proofs (20261206010000_courier_private_handoff_proofs.sql)`
- `20261206013000 — courier_support_center (20261206013000_courier_support_center.sql)`
- `20261206020000 — courier_sos_alerts (20261206020000_courier_sos_alerts.sql)`
- `20261206023000 — courier_delivery_ratings (20261206023000_courier_delivery_ratings.sql)`
- `20261206030000 — courier_demand_insights (20261206030000_courier_demand_insights.sql)`
- `20261206033000 — courier_per_order_earnings (20261206033000_courier_per_order_earnings.sql)`
- `20261206040000 — courier_shift_requests (20261206040000_courier_shift_requests.sql)`
- `20261206041000 — apply_courier_shift_requests_to_availability (20261206041000_apply_courier_shift_requests_to_availability.sql)`
- `20261206050000 — restrict_courier_location_trigger_function (20261206050000_restrict_courier_location_trigger_function.sql)`
- `20261207100000 — expand_platform_staff_permissions (20261207100000_expand_platform_staff_permissions.sql)`
- `20261207110000 — restaurant_pickup_location_for_food_orders (20261207110000_restaurant_pickup_location_for_food_orders.sql)`

## أسماء حية لا توجد محليًا
- `20261127172531 — initial_maaref_platform_schema`
- `20261127172534 — subscription_foundation`
- `20261127172551 — tighten_function_permissions`
- `20261127174113 — authenticated_public_business_directory`
- `20261127214952 — add_restaurants_and_delivery_accounts`
- `20261127215046 — restaurant_menus_and_delivery_coverage`
- `20261127234440 — verified_customer_reviews_foundation`
- `20261128005420 — ai_negotiation_foundation`
- `20261128005440 — tighten_negotiation_message_permissions`
- `20261128005539 — secure_negotiation_approval_and_indexes`
- `20261128012753 — platform_finance_ledger`
- `20261128012926 — secure_first_owner_claim`
- `20261129085146 — qafla_foundation`
- `20261129085215 — qafla_security_integrity_hardening`
- `20261129085221 — qafla_default_tenant_settings`
- `20261129085237 — qafla_policy_and_index_tuning`
- `20261129175738 — add_qafla_ai_governance`
- `20261129191209 — maaref_hybrid_ai_negotiation_governance`
- `20261130075527 — qafla_order_items_atomic_rpc`
- `20261130075535 — qafla_inbox_security_and_ai_indexes`
- `20261130075756 — qafla_ai_approval_execution_tracking`
- `20261130080447 — qafla_inbox_realtime_publication`
- `20261130080630 — qafla_expose_schema_data_api`
- `20261201195500 — restrict_delivery_price_calculation_to_service_role`
- `20261201211305 — extend_provider_matching_to_service_areas`
- `20261201211327 — guard_empty_city_in_provider_matching`
- `20261202082208 — create_marketplace_promotions`
- `20261202082358 — add_marketplace_promotion_moderation_policy`
- `20261202082429 — add_marketplace_promotion_admin_read_policy`
- `20261202161036 — create_marketplace_products_catalog`
- `20261202161256 — protect_product_moderation_and_allow_org_edits`
- `20261202185317 — add_secure_product_image_uploads`
- `20261202235730 — 20261203060000_secure_delivery_pickup_status_and_dispatch_guard`
- `20261203110107 — owner_organization_control_center`
- `20261203113919 — delivery_courier_company_join_workflow`
- `20261203114004 — delivery_courier_application_profile_fields`
- `20261203114040 — retire_direct_courier_email_add`
- `20261203114211 — employee_membership_codes_and_general_job_applications`
- `20261203114238 — include_all_non_customer_organizations_in_job_market`
- `20261203114324 — secure_legacy_payout_function`
- `20261203122240 — fix_membership_code_crypto_schema`
- `20261203122539 — courier_company_profiles_and_status_controls`
- `20261203122708 — enforce_suspended_courier_availability`
- `20261203123123 — reliable_courier_company_membership_lookup`
- `20261203131716 — normalize_delivery_request_city_matching`
- `20261203132549 — delivery_company_30m_reassignment_and_90m_expiry`
- `20261203132745 — restrict_delivery_timer_worker_execution`
- `20261203132938 — refine_delivery_timeout_notifications`
- `20261203232105 — add_platform_free_courier_dispatch`
- `20261203232125 — platform_courier_profile_and_task_rpcs`
- `20261203232135 — prevent_company_and_platform_courier_overlap`
- `20261203232239 — secure_platform_courier_data_and_route`
- `20261203232455 — prioritize_company_fallback_before_free_courier`
- `20261203232612 — free_courier_hours_and_leave_controls`
- `20261203232641 — include_free_courier_leave_in_shift_eligibility`
- `20261203232649 — allow_free_courier_active_task_after_shift`
- `20261203232728 — prevent_simultaneous_company_and_free_courier`
- `20261203232745 — free_courier_wallet_and_payouts`
- `20261203232908 — limit_free_courier_pending_offers`
- `20261203232914 — keep_location_for_pending_free_offer`
- `20261203232950 — admin_monitor_free_courier_assignments`
- `20261203233020 — count_offered_free_courier_tasks_in_admin`
- `20261203233053 — require_complete_parcel_route_before_free_dispatch`
- `20261203233143 — exclude_pending_entries_from_available_wallet_balance`
- `20261203233207 — require_approved_free_courier_for_shift`
- `20261203233231 — serialize_free_courier_payout_requests`
- `20261203233317 — allow_active_task_tracking_during_suspension`
- `20261203233408 — complete_request_after_free_courier_delivery`
- `20261203233423 — protect_accepted_free_courier_assignment`
- `20261203233444 — isolate_free_dispatch_lane_from_company_offers`
- `20261203233452 — advance_expired_free_courier_offers`
- `20261203233518 — sync_parcel_destination_city_for_free_courier_matching`
- `20261204001917 — maaref_temporary_courier_booking`
- `20261204002007 — maaref_temp_courier_attendance`
- `20261204002037 — maaref_temp_courier_attendance_guardrails`
- `20261204002635 — maaref_temp_courier_daily_shift_consistency`
- `20261204002803 — maaref_temp_courier_booking_duration_validation`
- `20261204002834 — maaref_temp_courier_attendance_daily_v2`
- `20261204002901 — secure_temp_courier_individual_requester_checks`
- `20261204003024 — maaref_temp_courier_work_log_history`
- `20261204003210 — temp_courier_source_precedence_company_membership`
- `20261204003301 — temp_courier_daily_wage_total_settlement`
- `20261204003405 — maaref_temp_courier_sos_alert`
- `20261204004259 — provision_company_courier_profile_on_acceptance`
- `20261204004538 — temp_courier_duration_consistency_constraint`
- `20261204004735 — temp_courier_service_area_filter_and_application_alerts`
- `20261204004822 — temp_courier_booking_notifications_by_service_area`
- `20261204005113 — delivery_handoff_otp_proof_and_status_guard`
- `20261204055247 — create_platform_ad_campaigns`
- `20261204055542 — harden_platform_ad_event_rpc`
- `20261206020321 — expand_scoped_platform_staff_permissions`
- `20261206021918 — add_owner_operational_feature_controls`
- `20261206022010 — enforce_scoped_bus_and_city_staff_permissions`
- `20261206023859 — add_role_aware_supervisor_app_access`
- `20261206024308 — enforce_staff_support_and_safety_permissions`
- `20261206024334 — allow_courier_staff_read_tools`
- `20261206024614 — enable_realtime_staff_support_chat`
- `20261206090859 — enforce_courier_and_finance_staff_permissions`
- `20261206090920 — audit_courier_staff_management_changes`
- `20261206091055 — restrict_courier_wallet_details_to_finance_staff`
- `20261206091221 — add_delivery_supervisor_operations_tools`
- `20261206091433 — expand_allowed_platform_staff_permissions`
- `20261206091553 — add_finance_supervisor_dashboard`
- `20261206091748 — add_subscription_and_operations_report_tools`
- `20261206091828 — add_finance_scoped_wallet_recipient_lookup`
- `20261206091925 — audit_courier_roster_zone_and_shift_changes`
- `20261206092219 — add_bus_passenger_dropoff_and_arrival_alerts`
- `20261206092319 — fix_bus_waitlist_destination_distance_validation`
- `20261206094054 — bus_boarding_cutoff_and_waitlist_promotion`
- `20261206094113 — secure_waitlist_helper_and_guard_boarding_close`
- `20261206101100 — bus_driver_wallet_platform_dues`
- `20261206101154 — bus_wallet_admin_controls`
- `20261206101252 — bus_trip_commission_rate_snapshot`
- `20261206101316 — bus_wallet_payment_balance_guard`
- `20261206101839 — bus_driver_levels_points`
- `20261206101914 — bus_admin_driver_levels_overview`
- `20261206121252 — restrict_anon_access_to_admin_security_definer_rpcs`

## أسماء متطابقة لكن أرقام إصدارات مختلفة
- `cloud_marketplace_onboarding_and_matching`: المحلي `20261127190000`، الحي `20261127173746`
- `private_auth_profile_bootstrap`: المحلي `20261127193000`، الحي `20261127174219`
- `offer_decision_workflow`: المحلي `20261127194500`، الحي `20261127174258`
- `whatsapp_inbox_foundation`: المحلي `20261127200000`، الحي `20261127174514`
- `whatsapp_conversation_history`: المحلي `20261127201500`، الحي `20261127174558`
- `lock_used_platform_owner_bootstrap`: المحلي `20261129040000`، الحي `20261129035352`
- `restaurant_menu_addons`: المحلي `20261201140000`، الحي `20261201195221`
- `link_food_orders_to_delivery_requests`: المحلي `20261201160000`، الحي `20261201195309`
- `target_food_orders_to_selected_restaurant`: المحلي `20261201190000`، الحي `20261201195324`
- `secure_delivery_handoff_details`: المحلي `20261201200000`، الحي `20261201195329`
- `delivery_courier_dispatch`: المحلي `20261201210000`، الحي `20261201195332`
- `courier_dispatch_accountability`: المحلي `20261201220000`، الحي `20261201195357`
- `restaurant_delivery_partners`: المحلي `20261201230000`، الحي `20261201195401`
- `courier_leave_wallet_incentives`: المحلي `20261201240000`، الحي `20261201195403`
- `courier_hours_compensation_settlement`: المحلي `20261201250000`، الحي `20261201195406`
- `courier_schedule_eligibility`: المحلي `20261201260000`، الحي `20261201195408`
- `delivery_finance_ledger_review`: المحلي `20261201270000`، الحي `20261201195411`
- `maaref_private_conversations`: المحلي `20261201290000`، الحي `20261201195426`
- `delivery_routes_and_km_pricing`: المحلي `20261202010000`، الحي `20261201195418`
- `delivery_route_quotes_per_company`: المحلي `20261202020000`، الحي `20261201195421`
- `delivery_pricing_management`: المحلي `20261202030000`، الحي `20261201195800`
- `delivery_courier_schedule_guard`: المحلي `20261202040000`، الحي `20261201200425`
- `delivery_dispatch_background_worker`: المحلي `20261202050000`، الحي `20261201200806`
- `restaurant_external_delivery_dispatch`: المحلي `20261202060000`، الحي `20261201203338`
- `secure_partner_external_routes`: المحلي `20261202061000`، الحي `20261201203503`
- `delivery_partner_coverage_and_offer_flow`: المحلي `20261202062000`، الحي `20261201203705`
- `external_dispatch_quota_exemption`: المحلي `20261202063000`، الحي `20261201203754`
- `intercity_partner_coverage`: المحلي `20261202064000`، الحي `20261201203824`
- `atomic_external_request_creation`: المحلي `20261202065000`، الحي `20261201203950`
- `restrict_external_request_rpc`: المحلي `20261202066000`، الحي `20261201204045`
- `sequential_restaurant_partner_dispatch`: المحلي `20261202067000`، الحي `20261201204229`
- `remove_legacy_external_route_rpc`: المحلي `20261202068000`، الحي `20261201204306`
- `maaref_ai_reports`: المحلي `20261202070000`، الحي `20261201204659`
- `maaref_ai_customer_reports`: المحلي `20261202071000`، الحي `20261201204832`
- `maaref_courier_reports`: المحلي `20261202072000`، الحي `20261201204950`
- `correct_courier_report_statuses`: المحلي `20261202073000`، الحي `20261201205038`
- `add_delivery_courier_by_email`: المحلي `20261202080000`، الحي `20261202064450`
- `allow_contractor_organization_registration`: المحلي `20261202100000`، الحي `20261202071243`
- `platform_staff_permissions`: المحلي `20261203020000`، الحي `20261202230442`
- `admin_user_directory`: المحلي `20261203030000`، الحي `20261202230922`
- `secure_dashboard_report_permissions`: المحلي `20261203040000`، الحي `20261202231401`
- `guard_notification_dispatch_secret`: المحلي `20261203050000`، الحي `20261202231438`
- `first_month_full_feature_trial`: المحلي `20261203110000`، الحي `20261203082150`
- `admin_courier_control_center_tracking`: المحلي `20261204114500`، الحي `20261204095623`
- `fix_shared_courier_location_history_trigger`: المحلي `20261205220000`، الحي `20261205213802`
- `enable_admin_courier_location_history_rls`: المحلي `20261206060000`، الحي `20261205225139`

## ملاحظات
- `courier_delivery_ratings` و`courier_demand_insights` لا يظهر اسماهما في سجل Supabase، لكن الجدول ودوال التقييم، ودالة مؤشرات الطلب موجودة في المخطط الحي. يرجح تطبيقهما يدويًا أو عبر مصدر آخر؛ لا يُعاد تطبيقهما قبل إثبات مصدر التنفيذ.
- تمت إزالة مجموعتي التوقيت المكرر بإعادة مواءمة ملفي دعم المندوب مع رقمي الإصدار المسجلين في Supabase. عدد مجموعات التكرار الآن: **0**.

## الإجراء الآمن
1. استعادة ملفات SQL الأصلية لكل إصدار حي مفقود من Git history أو مصدر نسخ احتياطي موثوق.
2. مراجعة الملفات المحلية غير المسجلة؛ قد تكون مطبقة يدويًا أو مكافئة لترحيلات أخرى.
3. مراجعة اختلافات أرقام الإصدارات الـ46 وتوثيق المصدر قبل أي إعادة تسمية.
4. التحقق من تعريفات الدوال والقيود والفهارس وسياسات RLS، لا الاكتفاء بوجود اسم الجدول.
5. بناء نسخة غير إنتاجية وإجراء dry-run واختبارات ترحيل عليها قبل أي نشر.


### تحديث إضافي بعد فحص واجهات التطبيق
- أصبح عدد الملفات المحلية **146** بعد إضافة ترحيل معلّق لإنشاء `public.is_platform_owner()`، وهو RPC آمن تحتاجه دالة AI workforce؛ لا يوجد هذا RPC في قاعدة البيانات الحية حاليًا.
- أصبح عدد الملفات المحلية غير المسجلة في سجل Supabase **25**. من بينها ترحيل موقع استلام المطعم `20261207110000_restaurant_pickup_location_for_food_orders.sql` وترحيل owner-check الجديد `20261207120000_expose_platform_owner_check_for_ai_workforce.sql`.
- تدقيق كل صفحات HTML الـ16 رصد **208 أسماء RPC** مستخدمة. توجد **205** في قاعدة البيانات الحية؛ الثلاثة غير الموجودة هي `is_platform_owner` و`get_restaurant_pickup_location` و`save_restaurant_pickup_location`. لا تُعد هذه الدوال مطبقة لمجرد وجود ملفاتها المحلية.
- تم تجهيز ترحيل owner-check وترحيل موقع الاستلام على فرع التطوير فقط. لم يتم تطبيقهما على Supabase. كما صُحح فحص ملكية طلب التوصيل في ترحيل موقع الاستلام ليعتمد على `service_requests.created_by` بدل عضوية المستخدم في مؤسسة المطعم، حتى لا يُرفض العميل صاحب الطلب.
- أضيفت سياسة CORS لعنوان `https://maaref.pages.dev` إلى جانب GitHub Pages في مصدر Edge Function، مع فحص origin محدد. لم يتم نشر Edge Function.


### مطابقة الاسم بعد تطبيع بادئة الإصدار
- التطابق الحرفي (رقم الإصدار + الاسم): **121**.
- عند إزالة بادئة رقم الإصدار من الاسم ومقارنة اسم الترحيل فقط، يرتفع التطابق إلى **122**؛ لأن إصدار Supabase `20261202235730` مسجل باسم يتضمن بادئة إضافية `20261203060000_` لملف الحماية `secure_delivery_pickup_status_and_dispatch_guard`.
- بعد هذا التطبيع، تبقى **24** ملفات محلية بلا اسم مطابق، و**116** إصدارًا حيًا بلا ملف محلي ذي اسم مطابق. هذا التطبيع لا يثبت أن محتوى SQL متطابق.
- فحص الكتالوج يؤكد أن بعض كائنات الملفات المحلية غير المتطابقة موجودة بالفعل في قاعدة البيانات، ومنها جداول التفاوض والقائمة والمناطق، ووظائف دعم المندوب والتقييم ومؤشرات الطلب. بعض الوظائف موجودة في مخطط `private` لا `public`، مثل `private.handle_new_user` و`private.create_negotiation_session_for_offer` و`private.can_view_courier_handoff_photo`.
- لذلك لا يصح تصنيف كل ملف محلي غير مطابق على أنه ترحيل غير مطبق، ولا يصح تطبيقه لمجرد غياب اسمه من سجل الترحيلات. يلزم مقارنة كل ملف بكائناته الحية وتعريفاتها وسياساتها.


## تحقق حي إضافي — 7 ديسمبر 2026
- أُعيد حساب المطابقة مباشرة من قائمة ملفات فرع التطوير وسجل Supabase: 146 ملفًا محليًا، 238 ترحيلًا حيًا، 121 تطابقًا تامًا للإصدار والاسم، 25 محليًا غير مسجل، و117 سجلًا حيًا لا يملك ملفًا محليًا مطابقًا. آخر ترحيل حي هو `20261206162412_harden_bus_table_direct_access`.
- تأكد وجود `service_requests` وحقول `parent_request_id` و`request_type` اللازمة لمسار طلب الطعام، مع عدم وجود جدول مستقل باسم `food_orders` أو `delivery_requests` (المسار يعتمد على `service_requests`).
- لا يوجد في قاعدة البيانات الحية جدول `restaurant_pickup_locations` ولا الدالتان `get_restaurant_pickup_location` و`save_restaurant_pickup_location` ولا الدالة `is_platform_owner`. هذه العناصر موجودة في ترحيلات التطوير فقط.
- حالة البيانات الحالية: 3 طلبات خدمة من نوع delivery وكلها cancelled، ولا توجد طلبات food_order؛ لذا لا يمكن اعتبار رحلة طلب الطعام قد اختُبرت حيًا.
- لا تنفذ `db push` أو تطبق ترحيلات محلية قبل معالجة فجوة الـ117 سجلًا الحي ومواءمة الـ25 ملفًا المحلي غير المسجل ومراجعة اختلافات الأسماء/الإصدارات. هذا التقرير ليس موافقة على تعديل قاعدة البيانات.
