# إعداد منصة المعارف وربط Supabase

## المشروع المتصل
- اسم مشروع Supabase: `al-maaref-platform`
- Project Ref: `llkxjglbxxsrhagjfhqx`
- حالة المشروع وقت آخر فحص: ACTIVE_HEALTHY
- بوابة المنصة العامة: `index.html`.
- لوحة المالك والإدارة: `admin.html`.
- واجهة العميل: `customer.html`، وواجهة مقدم الخدمة: `provider.html`.
- مخطط قاعدة البيانات الأساسي: `supabase/schema.sql` (مرجع لإنشاء مشروع جديد فقط، لا تعِد تشغيله على المشروع الحالي).

## الترحيلات المطبقة فعليًا على Supabase
تمت مراجعة سجل Supabase مباشرة بتاريخ 2026-11-30. السجل يحتوي 34 ترحيلًا مطبقًا؛ القائمة التالية هي المرجع الفعلي، ولا تعِد تشغيل أي ترحيل منها:

1. `20261127172531_initial_maaref_platform_schema`
2. `20261127172534_subscription_foundation`
3. `20261127172551_tighten_function_permissions`
4. `20261127173046_subscription_policy_and_private_rls_helpers`
5. `20261127173746_cloud_marketplace_onboarding_and_matching`
6. `20261127174113_authenticated_public_business_directory`
7. `20261127174219_private_auth_profile_bootstrap`
8. `20261127174258_offer_decision_workflow`
9. `20261127174514_whatsapp_inbox_foundation`
10. `20261127174558_whatsapp_conversation_history`
11. `20261127214952_add_restaurants_and_delivery_accounts`
12. `20261127215046_restaurant_menus_and_delivery_coverage`
13. `20261127234440_verified_customer_reviews_foundation`
14. `20261128005420_ai_negotiation_foundation`
15. `20261128005440_tighten_negotiation_message_permissions`
16. `20261128005539_secure_negotiation_approval_and_indexes`
17. `20261128012753_platform_finance_ledger`
18. `20261128012926_secure_first_owner_claim`
19. `20261128072836_performance_indexes_and_rls_initplan`
20. `20261128074735_enable_marketplace_realtime_updates`
21. `20261128224954_enforce_subscription_feature_limits`
22. `20261128225107_serialize_subscription_quota_checks`
23. `20261128225140_allow_first_owner_under_free_quota`
24. `20261129035352_lock_used_platform_owner_bootstrap`
25. `20261129085146_qafla_foundation`
26. `20261129085215_qafla_security_integrity_hardening`
27. `20261129085221_qafla_default_tenant_settings`
28. `20261129085237_qafla_policy_and_index_tuning`
29. `20261129175738_add_qafla_ai_governance`
30. `20261129191209_maaref_hybrid_ai_negotiation_governance`
31. `20261130004355_restrict_identity_policies_to_authenticated`
32. `20261130004520_platform_admin_read_analytics_data`
33. `20261130004646_require_authorized_roles_for_agreement_approval`
34. `20261130004741_consolidate_admin_rls_and_fix_public_plan_read`

## ما يعمل في الواجهة
- اتصال Supabase باستخدام Project URL وpublishable key.
- لوحة المالك محمية بصلاحية `platform_admins` عبر دالة تحقق من جهة قاعدة البيانات؛ لا يكفي إخفاء رابطها.
- تسجيل الدخول عبر OTP للهاتف.
- إنشاء نشاط وعضوية مالك في معاملة واحدة بواسطة `create_organization_with_owner`.
- دليل الأنشطة العامة.
- نشر الطلبات والعروض في قاعدة البيانات المشتركة.
- مطابقة الطلبات حسب التخصص والمنطقة.
- قبول/رفض العروض من صاحب الطلب، وتحويل الطلب إلى قيد التنفيذ عند القبول.
- تحديث القوائم بعد تسجيل الدخول وإضافة البيانات.

## WhatsApp Webhook المنشور
- الوظيفة: `whatsapp-webhook` (منشورة، وتتحقق من توقيع Meta).
- الرابط: `https://llkxjglbxxsrhagjfhqx.supabase.co/functions/v1/whatsapp-webhook`
- المصدر: `supabase/functions/whatsapp-webhook/index.ts`.
- تحفظ الرسائل الواردة وسجل الردود في `public.whatsapp_inbox`، وتمنع تكرار الرد على نفس معرّف الرسالة.
- يمكنها إنشاء رد عربي عبر OpenAI وإرساله من WhatsApp بعد ضبط جميع الأسرار. لا تُرسل ردودًا تلقائية قبل إعدادها.

## ما يجب إعداده يدويًا
1. في Supabase: Authentication → Providers → Phone، فعّل تسجيل الهاتف.
2. لا تستخدم SMS كقناة بديلة. اربط Twilio Verify مع قناة WhatsApp، وأدخل بيانات Verify Service في إعداد Phone Provider وفق `WHATSAPP_LOGIN_SETUP.md`.
3. اختبر إرسال الرمز والتحقق منه على هاتف فعلي.
4. تم بالفعل تفعيل مالك واحد في `public.platform_admins` باستخدام رمز التفعيل لمرة واحدة. بعد نجاح التفعيل سُحبت صلاحية استدعاء وظيفة التفعيل من حسابات المستخدمين. لا تعِد تنفيذ خطوة إضافة المالك ولا تنشئ مالكًا ثانيًا. لوحة الإدارة تتحقق من الصلاحية عبر `get_platform_subscription_dashboard`.
5. اختبر حسابين مختلفين للتأكد من أن كل حساب يرى بياناته الخاصة وما هو معلن للعامة فقط.
6. من Supabase → Edge Functions → Secrets أضف: `WHATSAPP_VERIFY_TOKEN` (قيمة تختارها أنت وتضعها نفسها في إعداد Meta)، و`WHATSAPP_APP_SECRET`، و`WHATSAPP_ACCESS_TOKEN`، و`WHATSAPP_PHONE_NUMBER_ID`، و`OPENAI_API_KEY`. اترك `SUPABASE_SERVICE_ROLE_KEY` ضمن أسرار Supabase الافتراضية ولا تنشره. متغير `OPENAI_MODEL` اختياري؛ الافتراضي للمفاوض الذكي `gpt-6.1-sol`، والافتراضي لردود واتساب `gpt-6-luna`. إذا ضبطت `OPENAI_MODEL` فسيتم استخدام القيمة نفسها في الوظيفتين. يمكن ضبط `WHATSAPP_GRAPH_VERSION` اختياريًا؛ الافتراضي `v27.0`.
7. في لوحة Meta أضف رابط Webhook أعلاه ورمز التحقق نفسه، ثم اشترك في حقل `messages`.
8. اختبر برسالة من رقم آخر. لا يبدأ الرد التلقائي قبل إضافة أسرار OpenAI وWhatsApp الصحيحة.

## الأمان
- لا تشارك `service_role` أو مفاتيح سرية في الواجهة أو GitHub.
- لا تضع WhatsApp access token أو مفاتيح الذكاء الاصطناعي في المتصفح.
- لا تقبل دفعة أو تفعّل اشتراكًا بناءً على نتيجة يرسلها المتصفح؛ يجب التحقق من Webhook في الخادم.
- لا تعتمد عرض سعر أو اتفاقًا ماليًا دون موافقة بشرية.

## ما لم يكتمل
- إعداد Meta WhatsApp Business Cloud API وربط Webhook بالأسرار الفعلية (الوظيفة منشورة ونشطة، لكنها لا ترد قبل الإعداد).
- إضافة مفتاح OpenAI الصحيح واختبار الردود الآلية على واتساب والمفاوض الذكي.
- بوابة دفع إلكتروني مصرية.
- تذكيرات الاشتراك، وربط بوابة الدفع، وتفعيل التجديد التلقائي بعد موافقة المستخدم. حدود الطلبات والعروض وأعضاء الفريق أصبحت مفروضة من قاعدة البيانات.
- اختبار OTP وRLS على حسابات حقيقية قبل الإطلاق. فعّل أيضًا حماية كلمات المرور المسربة من إعدادات Supabase Auth؛ أظهر فحص الأمان أنها غير مفعلة حاليًا.
