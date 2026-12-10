# تقرير مطابقة ترحيلات معارف — 8 ديسمبر 2026

## النتيجة الحالية

- مشروع Supabase: `llkxjglbxxsrhagjfhqx`
- الفرع المفحوص: `feature/maaref-ai-workforce-free`
- commit المفحوص: `5b5a923407978b99d7a4adbb1a0a37a1babb3233`
- سجل قاعدة الإنتاج: **238** ترحيلًا.
- ملفات SQL المحلية: **146** ملفًا.
- تطابق الإصدار (version) بين الطرفين: **121**.
- سجلات إنتاج بلا ملف محلي يحمل الإصدار نفسه: **117**.
- ملفات محلية لا يوجد سجل إنتاج يحمل الإصدار نفسه: **25**.

هذا فحص أسماء وإصدارات فقط، وليس إثباتًا أن محتوى أي ملف بديل يطابق SQL الذي نُفذ تاريخيًا. لا يجوز اعتماد تشابه الأسماء أو الكلمات كدليل تكافؤ.

## سجلات الإنتاج التي لا يوجد لها ملف محلي بنفس الإصدار

| الإصدار | اسم الترحيل في الإنتاج |
|---|---|
| `20261127172531` | `initial_maaref_platform_schema` |
| `20261127172534` | `subscription_foundation` |
| `20261127172551` | `tighten_function_permissions` |
| `20261127174113` | `authenticated_public_business_directory` |
| `20261127214952` | `add_restaurants_and_delivery_accounts` |
| `20261127215046` | `restaurant_menus_and_delivery_coverage` |
| `20261127234440` | `verified_customer_reviews_foundation` |
| `20261128005420` | `ai_negotiation_foundation` |
| `20261128005440` | `tighten_negotiation_message_permissions` |
| `20261128005539` | `secure_negotiation_approval_and_indexes` |
| `20261128012753` | `platform_finance_ledger` |
| `20261128012926` | `secure_first_owner_claim` |
| `20261129085146` | `qafla_foundation` |
| `20261129085215` | `qafla_security_integrity_hardening` |
| `20261129085221` | `qafla_default_tenant_settings` |
| `20261129085237` | `qafla_policy_and_index_tuning` |
| `20261129175738` | `add_qafla_ai_governance` |
| `20261129191209` | `maaref_hybrid_ai_negotiation_governance` |
| `20261130075527` | `qafla_order_items_atomic_rpc` |
| `20261130075535` | `qafla_inbox_security_and_ai_indexes` |
| `20261130075756` | `qafla_ai_approval_execution_tracking` |
| `20261130080447` | `qafla_inbox_realtime_publication` |
| `20261130080630` | `qafla_expose_schema_data_api` |
| `20261201195500` | `restrict_delivery_price_calculation_to_service_role` |
| `20261201211305` | `extend_provider_matching_to_service_areas` |
| `20261201211327` | `guard_empty_city_in_provider_matching` |
| `20261202082208` | `create_marketplace_promotions` |
| `20261202082358` | `add_marketplace_promotion_moderation_policy` |
| `20261202082429` | `add_marketplace_promotion_admin_read_policy` |
| `20261202161036` | `create_marketplace_products_catalog` |
| `20261202161256` | `protect_product_moderation_and_allow_org_edits` |
| `20261202185317` | `add_secure_product_image_uploads` |
| `20261202235730` | `20261203060000_secure_delivery_pickup_status_and_dispatch_guard` |
| `20261203110107` | `owner_organization_control_center` |
| `20261203113919` | `delivery_courier_company_join_workflow` |
| `20261203114004` | `delivery_courier_application_profile_fields` |
| `20261203114040` | `retire_direct_courier_email_add` |
| `20261203114211` | `employee_membership_codes_and_general_job_applications` |
| `20261203114238` | `include_all_non_customer_organizations_in_job_market` |
| `20261203114324` | `secure_legacy_payout_function` |
| `20261203122240` | `fix_membership_code_crypto_schema` |
| `20261203122539` | `courier_company_profiles_and_status_controls` |
| `20261203122708` | `enforce_suspended_courier_availability` |
| `20261203123123` | `reliable_courier_company_membership_lookup` |
| `20261203131716` | `normalize_delivery_request_city_matching` |
| `20261203132549` | `delivery_company_30m_reassignment_and_90m_expiry` |
| `20261203132745` | `restrict_delivery_timer_worker_execution` |
| `20261203132938` | `refine_delivery_timeout_notifications` |
| `20261203232105` | `add_platform_free_courier_dispatch` |
| `20261203232125` | `platform_courier_profile_and_task_rpcs` |
| `20261203232135` | `prevent_company_and_platform_courier_overlap` |
| `20261203232239` | `secure_platform_courier_data_and_route` |
| `20261203232455` | `prioritize_company_fallback_before_free_courier` |
| `20261203232612` | `free_courier_hours_and_leave_controls` |
| `20261203232641` | `include_free_courier_leave_in_shift_eligibility` |
| `20261203232649` | `allow_free_courier_active_task_after_shift` |
| `20261203232728` | `prevent_simultaneous_company_and_free_courier` |
| `20261203232745` | `free_courier_wallet_and_payouts` |
| `20261203232908` | `limit_free_courier_pending_offers` |
| `20261203232914` | `keep_location_for_pending_free_offer` |
| `20261203232950` | `admin_monitor_free_courier_assignments` |
| `20261203233020` | `count_offered_free_courier_tasks_in_admin` |
| `20261203233053` | `require_complete_parcel_route_before_free_dispatch` |
| `20261203233143` | `exclude_pending_entries_from_available_wallet_balance` |
| `20261203233207` | `require_approved_free_courier_for_shift` |
| `20261203233231` | `serialize_free_courier_payout_requests` |
| `20261203233317` | `allow_active_task_tracking_during_suspension` |
| `20261203233408` | `complete_request_after_free_courier_delivery` |
| `20261203233423` | `protect_accepted_free_courier_assignment` |
| `20261203233444` | `isolate_free_dispatch_lane_from_company_offers` |
| `20261203233452` | `advance_expired_free_courier_offers` |
| `20261203233518` | `sync_parcel_destination_city_for_free_courier_matching` |
| `20261204001917` | `maaref_temporary_courier_booking` |
| `20261204002007` | `maaref_temp_courier_attendance` |
| `20261204002037` | `maaref_temp_courier_attendance_guardrails` |
| `20261204002635` | `maaref_temp_courier_daily_shift_consistency` |
| `20261204002803` | `maaref_temp_courier_booking_duration_validation` |
| `20261204002834` | `maaref_temp_courier_attendance_daily_v2` |
| `20261204002901` | `secure_temp_courier_individual_requester_checks` |
| `20261204003024` | `maaref_temp_courier_work_log_history` |
| `20261204003210` | `temp_courier_source_precedence_company_membership` |
| `20261204003301` | `temp_courier_daily_wage_total_settlement` |
| `20261204003405` | `maaref_temp_courier_sos_alert` |
| `20261204004259` | `provision_company_courier_profile_on_acceptance` |
| `20261204004538` | `temp_courier_duration_consistency_constraint` |
| `20261204004735` | `temp_courier_service_area_filter_and_application_alerts` |
| `20261204004822` | `temp_courier_booking_notifications_by_service_area` |
| `20261204005113` | `delivery_handoff_otp_proof_and_status_guard` |
| `20261204055247` | `create_platform_ad_campaigns` |
| `20261204055542` | `harden_platform_ad_event_rpc` |
| `20261206020321` | `expand_scoped_platform_staff_permissions` |
| `20261206021918` | `add_owner_operational_feature_controls` |
| `20261206022010` | `enforce_scoped_bus_and_city_staff_permissions` |
| `20261206023859` | `add_role_aware_supervisor_app_access` |
| `20261206024308` | `enforce_staff_support_and_safety_permissions` |
| `20261206024334` | `allow_courier_staff_read_tools` |
| `20261206024614` | `enable_realtime_staff_support_chat` |
| `20261206090859` | `enforce_courier_and_finance_staff_permissions` |
| `20261206090920` | `audit_courier_staff_management_changes` |
| `20261206091055` | `restrict_courier_wallet_details_to_finance_staff` |
| `20261206091221` | `add_delivery_supervisor_operations_tools` |
| `20261206091433` | `expand_allowed_platform_staff_permissions` |
| `20261206091553` | `add_finance_supervisor_dashboard` |
| `20261206091748` | `add_subscription_and_operations_report_tools` |
| `20261206091828` | `add_finance_scoped_wallet_recipient_lookup` |
| `20261206091925` | `audit_courier_roster_zone_and_shift_changes` |
| `20261206092219` | `add_bus_passenger_dropoff_and_arrival_alerts` |
| `20261206092319` | `fix_bus_waitlist_destination_distance_validation` |
| `20261206094054` | `bus_boarding_cutoff_and_waitlist_promotion` |
| `20261206094113` | `secure_waitlist_helper_and_guard_boarding_close` |
| `20261206101100` | `bus_driver_wallet_platform_dues` |
| `20261206101154` | `bus_wallet_admin_controls` |
| `20261206101252` | `bus_trip_commission_rate_snapshot` |
| `20261206101316` | `bus_wallet_payment_balance_guard` |
| `20261206101839` | `bus_driver_levels_points` |
| `20261206101914` | `bus_admin_driver_levels_overview` |
| `20261206121252` | `restrict_anon_access_to_admin_security_definer_rpcs` |

## الملفات المحلية التي لا يوجد لها إصدار مطابق في سجل الإنتاج

- `20261127191500_authenticated_business_directory.sql`
- `20261127_directory_and_profiles.sql`
- `20261130123000_lock_offer_updates_behind_decision_rpc.sql`
- `20261130130000_enable_restaurant_and_delivery_sectors.sql`
- `20261130150000_secure_service_request_completion.sql`
- `20261130160000_negotiation_foundation_and_private_messages.sql`
- `20261130170000_secure_agreement_proposal.sql`
- `20261130180000_restaurant_menu_and_delivery_areas.sql`
- `20261201090000_sector_aware_provider_matching.sql`
- `20261201120000_disable_legacy_paid_trial.sql`
- `20261201280000_dispatch_respects_work_schedules.sql`
- `20261203010000_admin_organization_moderation_and_audit.sql`
- `20261203060000_secure_delivery_pickup_status_and_dispatch_guard.sql`
- `20261206010000_courier_private_handoff_proofs.sql`
- `20261206013000_courier_support_center.sql`
- `20261206020000_courier_sos_alerts.sql`
- `20261206023000_courier_delivery_ratings.sql`
- `20261206030000_courier_demand_insights.sql`
- `20261206033000_courier_per_order_earnings.sql`
- `20261206040000_courier_shift_requests.sql`
- `20261206041000_apply_courier_shift_requests_to_availability.sql`
- `20261206050000_restrict_courier_location_trigger_function.sql`
- `20261207100000_expand_platform_staff_permissions.sql`
- `20261207110000_restaurant_pickup_location_for_food_orders.sql`
- `20261207120000_expose_platform_owner_check_for_ai_workforce.sql`

## ما يمكن استنتاجه بأمان

- توجد حالات واضحة لملفات محلية قد تكون بدائل أو إعادة تسمية لبعض الترحيلات الحية، لكن لا يمكن اعتمادها قبل مقارنة SQL الكامل.
- من الأمثلة التي تحتاج مراجعة محتوى لا أسماء فقط: `authenticated_public_business_directory` مقابل `20261127191500_authenticated_business_directory.sql`، و`20261203060000_secure_delivery_pickup_status_and_dispatch_guard` مقابل سجل الإنتاج `20261202235730`.
- لا يوجد دليل كافٍ في هذه المطابقة وحدها لاستعادة جميع الترحيلات الـ117 أو لتسوية الملفات الـ25.
- لا ننشئ ملفات فارغة لتسكين سجل الترحيلات، ولا نعيد تسمية الملفات عشوائيًا، ولا نستخدم `db push` أو `migration repair` قبل مراجعة كل SQL والأثر الفعلي.

## الخطوة الفنية التالية

1. استعادة SQL الأصلي من Git history أو نسخة احتياطية موثوقة لكل إصدار مفقود.
2. عند غياب المصدر الأصلي، توثيق ذلك كفجوة تتطلب مراجعة بشرية بدل اختراع migration.
3. مقارنة محتوى الملفات المحلية غير المسجلة مع سجل الإنتاج، وتحديد هل هي ملفات قديمة، أو تغييرات لم تُطبق، أو ترحيلات بديلة.
4. بناء خطة reconciliation مرتبة حسب الاعتماديات، ثم اختبارها على قاعدة staging مطابقة قبل أي إجراء إنتاجي.

## حالة الإنتاج — قراءة فقط

- `maaref_notification_jobs`: 18 pending و0 processing.
- `maaref_push_subscriptions`: 0.
- مجدول `maaref-notification-dispatch-every-minute` نشط كل دقيقة.
- أسرار `maaref_project_url` و`maaref_service_role_key` موجودة بأطوال قصيرة تدل على أنها placeholder/غير جاهزة؛ لم تتم قراءة قيمة أي سر.
- Edge Function `maaref-notification-dispatcher` نشطة بالإصدار 3، و`ai-negotiator` نشطة بالإصدار 18.
- RPCs التالية غير موجودة في الإنتاج وقت الفحص: `get_restaurant_pickup_location`, `save_restaurant_pickup_location`, `is_platform_owner`.
- جدول `bus_routes` موجود لكنه فارغ (0)، ولا توجد بيانات تشغيل باص جاهزة وفق الفحص الحالي.

## قرار التسليم

**لا merge، لا deploy، لا SQL changes، ولا تغيير DNS.** المطلوب الآن استعادة مصدر الترحيلات ومراجعة فجوات وظائف الإنتاج قبل إصدار مرشح. نجاح CI لا يثبت اكتمال قاعدة البيانات أو اختبار الرحلات الفعلية.


## تدقيق استدعاءات RPC في جميع صفحات HTML — 8 ديسمبر 2026

- تمت مراجعة 17 صفحة HTML في فرع التطوير واستخراج 208 اسم RPC فريدًا مستخدمًا عبر `.rpc(...)`.
- تمت مطابقتها مع دوال `public` في قاعدة الإنتاج قراءة فقط: 205 دوال موجودة، و3 غير موجودة.
- الدوال غير الموجودة:
  - `get_restaurant_pickup_location` — تستخدمها `business-tools.html`.
  - `save_restaurant_pickup_location` — تستخدمها `business-tools.html`.
  - `is_platform_owner` — تستخدمها `ai-workforce.html` فقط، ومسار الموظفين الافتراضيين مؤجل ولا يدخل الإطلاق الأول.
- صفحة `business-tools.html` تتعامل بالفعل مع غياب دوال موقع الاستلام: عند ظهور خطأ function/schema cache تُعطّل حقول موقع الاستلام وأزرار الحفظ وGPS وتعرض رسالة بأن الميزة غير مفعلة بعد، مع إبقاء بقية أدوات المطعم متاحة.
- يوجد ملف migration محلي `20261207110000_restaurant_pickup_location_for_food_orders.sql` يعرّف دوال موقع الاستلام والجدول، لكنه غير مسجل في تاريخ الإنتاج الحالي. لا تطبقه منفردًا بسبب migration drift، ولا تُفعّل الميزة قبل reconciliation واختبارها.
- النتيجة: لا توجد دوال RPC مفقودة أخرى في صفحات HTML الـ17 ضمن هذا الفحص الثابت. هذا لا يثبت صحة كل signature/parameter أو صلاحيات RLS، ولا يغني عن E2E بحسابات فعلية منفصلة.


## توسيع البحث عن ملفات الترحيلات الأصلية — 8 ديسمبر 2026

- تمت مراجعة شجرة ملفات SQL في الفروع الإحدى عشرة الموجودة بالمستودع: `main`، `integration/maaref-release`، `qa/maaref-release-validation`، فرعي workforce، وثلاثة فروع باص، وفرع التفاوض، وفرعي cloud.
- لم يظهر أي من إصدارات الترحيلات الـ117 المفقودة في أي فرع آخر.
- تمت مراجعة GitHub commit history لستة ملفات موزعة من بداية الفترة ووسطها ونهايتها؛ جميعها أعادت سجل commits فارغًا، ومنها `20261127172531_initial_maaref_platform_schema.sql`.
- النتيجة: لا يمكن استعادة SQL الأصلي من فروع أو تاريخ GitHub المتاح حاليًا. المطلوب نسخة احتياطية موثوقة أو مستودع/حساب قديم يحتفظ بالملفات الأصلية. لا ننشئ بدائل SQL تخمينية ولا نستخدم `migration repair`.

## مراجعة تشغيل الإشعارات — نتيجة مباشرة

- Edge Function `maaref-notification-dispatcher` نشطة، الإصدار 3، وتتحقق من Service Role أو Dispatch Secret قبل تنفيذ الإرسال.
- Cron نشط كل دقيقة، لكن أمره لا ينفذ `net.http_post` إلا إذا كان `maaref_project_url` يبدأ بـ HTTPS وكان `maaref_service_role_key` أطول من 100 حرف ولا يبدأ بنص placeholder.
- بيانات Vault الوصفية تؤكد أن `maaref_project_url` طوله 40 حرفًا و`maaref_service_role_key` طوله 25 حرفًا؛ بالتالي شرط الإرسال غير متحقق حاليًا. قيمة السر نفسها لم تُقرأ.
- Cron يسجل تشغيلًا ناجحًا لأنه ينفذ استعلام الشرط؛ هذا **ليس** إثباتًا لإرسال إشعار.
- سجل `net._http_response` يحتوي 360 استجابة HTTP 403 قديمة، آخرها 2 ديسمبر 2026، بنص `Forbidden`. لا توجد طلبات HTTP في الطابور حاليًا، ولا توجد استجابات أحدث من ذلك.
- جدول المهام: 18 pending، وكلها attempts=0 ولا تحمل last_error. لا توجد اشتراكات Push. هذا يتفق مع تخطي شرط Cron وعدم إرسال أي طلب حاليًا.
- لا نغير سرًا أو نعرضه من المحادثة. مالك المشروع يحدّث `maaref_project_url` و`maaref_service_role_key` في Vault بنفسه، ثم يعاد اختبار الإرسال.

## حالة فرع الإصدار

- فرع `feature/maaref-ai-workforce-free` عند commit `2d8fabc899ae2ba601c709d4f0e69052089dc97c`.
- مقارنة GitHub: 365 commit متقدمًا عن `main`، ولا commits متأخرة.
- لا توجد GitHub Actions push runs مرتبطة بهذا commit، وCombined Status فارغ. لذلك لا ننسب إليه نجاح CI حتى يتم تشغيل الفحوص على هذا الرأس.
- لا دمج أو نشر أو تغيير قاعدة بيانات أو DNS في هذا الفحص.


## توافق نسخة عامل الإشعارات مع قاعدة الإنتاج

- مصدر العامل في فرع التطوير يحتوي على حماية روابط HTTPS داخل نطاق التطبيق، وآلية lease تعتمد على العمود `claimed_at`، واستعادة المهام العالقة بحالة `processing`.
- نسخة العامل المنشورة في Supabase هي الإصدار 3، ومصدرها المنشور لا يحتوي على `resolveNotificationUrl` أو منطق `claimed_at`/lease الموجود في فرع التطوير.
- فحص `information_schema.columns` في الإنتاج أكد أن جدول `maaref_notification_jobs` لا يحتوي على العمود `claimed_at`.
- ملف `MAAREF_NOTIFICATION_JOB_LEASE_MIGRATION_PROPOSAL.sql` هو **اقتراح فقط** وليس migration مطبقًا. لا تنشر مصدر العامل الحالي قبل إضافة العمود وفهرسه بعد reconciliation واختبار الترحيل.
- ملف النشر `.github/workflows/deploy-supabase-functions.yml` لا يتضمن نشر `maaref-notification-dispatcher` أصلًا؛ نشره يحتاج خطوة مستقلة بعد إغلاق متطلبات قاعدة البيانات والأسرار.
- قرار آمن: إبقاء النسخة المنشورة كما هي وعدم استبدالها الآن. إغلاق شرط Vault أولًا، ثم reconciliation، ثم اختبار migration على staging، ثم نشر العامل الجديد واختباره في الإنتاج باختبار مضبوط.


## مقارنة فروع GitHub بتاريخ 8 ديسمبر

تمت مقارنة إصدارات ملفات migrations على الفروع الثلاثة مع 238 إصدارًا في قاعدة الإنتاج:

| الفرع | ملفات محلية | إصدارات مطابقة للإنتاج | إصدارات محلية غير مسجلة |
|---|---:|---:|---:|
| `main` | 136 | 66 | 68 |
| `integration/maaref-release` | 144 | 70 | 72 |
| `feature/maaref-ai-workforce-free` | 146 | 121 | 25 |

فرع التطوير هو المصدر المحلي الأكثر اكتمالًا حاليًا، لكن لا يزال 117 إصدارًا حيًا بلا ملف SQL محلي بنفس الإصدار. مقارنة main بفرع التطوير أظهرت 48 عملية rename؛ الإصدارات الجديدة لهذه الملفات تطابق السجلات الحية، ولا تفسر فجوة الـ117.

الاستنتاج: استعادة ملفات من main أو integration لن تحل فجوة الترحيلات، بل ستزيد التغطية سوءًا. يلزم البحث عن commit/repository/backup أقدم أو مصدر SQL موثوق مستقل. لا نُنشئ baseline أو نستخدم migration repair لإخفاء الفجوة.


## فحص مباشر إضافي لملحقات قاعدة الإنتاج

- `public.maaref_notification_jobs.claimed_at` غير موجود في الإنتاج.
- جدول `public.restaurant_pickup_locations` غير موجود.
- عدد `bus_routes` و`bus_trips` و`bus_bookings` في الإنتاج صفر.
- هذه النتائج تؤكد أن migration proposal لإضافة claimed_at وmigration موقع استلام المطعم لا يمكن نشرهما منفردين خارج خطة reconciliation الكاملة.
- لا تزال 18 مهمة إشعار pending، ولا توجد Push subscriptions. إعداد Vault الحالي placeholder/قصير، ولم تتم قراءة قيم الأسرار.
- لم يتم تطبيق أي SQL أو migration repair أو تغيير في الإنتاج.


## تحديث استعادة SQL من سجل Supabase — 10 ديسمبر 2026

### ما اكتُشف
- جدول `supabase_migrations.schema_migrations` يحتوي الأعمدة `version`, `name`, `statements`, `created_by`, `idempotency_key`, و`rollback`.
- السجل الحي ما زال 238 إصدارًا، وجميعها تحتوي نصوص SQL محفوظة في `statements`؛ لا توجد سجلات ذات `statements` فارغة.
- كل إصدار أعاد عنصرًا واحدًا في مصفوفة `statements`.
- عمود `rollback` فارغ في جميع الإصدارات الـ238؛ لا توجد أوامر تراجع محفوظة يمكن الاعتماد عليها.
- تمت استعادة نص SQL المسجل في الإنتاج للإصدارات الـ117 التي لا يوجد لها ملف محلي يحمل الإصدار نفسه. الحجم المجمع لهذه النصوص 574,056 حرفًا.
- حُفظت جميع النصوص كأرشيف JSON غير تنفيذي في:
  - `docs/database/live-migration-snapshots/README.md`
  - `docs/database/live-migration-snapshots/part-01.json` إلى `part-05.json`

### حدود الاستعادة
- المحتوى المحفوظ هو SQL الذي سجله Supabase بوصفه ما تم تنفيذه. قد لا يحتفظ بكل تعليقات المطور أو التنسيق الأصلي؛ لذلك لا نسميه نسخة byte-for-byte من ملفات المطور الأصلية.
- لا تضع هذه النصوص في `supabase/migrations` ولا تشغّلها. الأرشيف دليل للمقارنة وإعادة بناء تاريخ التنفيذ، وليس حزمة ترحيلات قابلة للتطبيق.
- التحديث الحالي لشجرة الفرع: 149 ملف SQL، منها 148 ملفًا يحمل إصدارًا زمنيًا؛ 121 إصدارًا محليًا موجود في سجل الإنتاج، و27 إصدارًا محليًا لا يظهر في سجل الإنتاج، بالإضافة إلى ملف واحد غير مؤرخ.
- لم نثبت بعد تطابق محتوى الملفات الـ121 ذات الإصدار المشترك مع SQL المنفذ. ظهرت اختلافات فعلية في عينات من الملفات؛ لذلك لا يكفي تطابق رقم الإصدار، ويجب مقارنة المحتوى لكل ملف قبل اعتماد manifest نهائي.

### الخطوة التالية
1. مقارنة كل ملف محلي يحمل إصدارًا موجودًا في الإنتاج مع نص التنفيذ المؤرشف، وتوثيق أي اختلاف.
2. تصنيف الـ27 ملفًا المحلي غير الموجود في سجل الإنتاج إلى: ميزة جديدة غير مطبقة، نسخة مكررة/بديلة، أو ملف غير صالح للإصدار.
3. إنشاء reconciliation manifest يحدد لكل إصدار: الملف المحلي، بصمة SQL المنفذ، حالة تطابق المحتوى، وقرار الاحتفاظ/الأرشفة.
4. لا `migration repair` ولا `db push` ولا تطبيق SQL على الإنتاج حتى مراجعة هذه الخريطة واختبارها في قاعدة معاينة مستقلة.


## مقارنة بصمات SQL بين ملفات الفرع والنص المنفذ — 10 ديسمبر 2026

تم إجراء مقارنة byte-for-byte باستخدام Git blob SHA-1 للملف المحلي مقابل SHA-1 للنص المخزن في `statements[1]` بسجل Supabase، لكل الملفات المحلية الـ148 ذات الإصدار الزمني:

| الحالة | العدد |
|---|---:|
| مطابق حرفيًا للنص المنفذ | 48 |
| الإصدار موجود لكن المحتوى مختلف عن النص المنفذ | 73 |
| الإصدار المحلي غير موجود في سجل الإنتاج | 27 |
| الإجمالي | 148 |

- هذا فحص بايتات، وليس حكمًا آليًا بأن كل اختلاف تغيير منطقي؛ بعض الاختلافات قد تكون تعليقات أو تنسيقًا، لكن عينات مفحوصة أظهرت أيضًا اختلافات SQL فعلية.
- تم حفظ التفاصيل والبصمات في `docs/database/live-migration-snapshots/reconciliation-manifest.json`.
- لذلك لا يكفي أن يحمل الملف المحلي رقم إصدار موجودًا في الإنتاج. يجب استعادة/مراجعة SQL المنفذ المؤرشف لكل إصدار مختلف، ثم تصنيف النسخة المحلية الحالية: تعديل لاحق، أو بديل، أو نسخة غير صالحة للتطبيق.
- الأرشيف يحتوي SQL المنفذ لكل 238 إصدارًا، لكنه لا يحل migration drift تلقائيًا؛ لم يتم تغيير مجلد migrations أو سجل الإنتاج.
