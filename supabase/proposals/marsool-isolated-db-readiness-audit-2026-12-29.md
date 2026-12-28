# تدقيق جاهزية قاعدة الاختبار المعزولة لمرسول — 2026-12-29

الحالة: تدقيق قراءة فقط؛ لا توجد migration تشغيلية جديدة ولا اختبار PostgreSQL ناجح مثبت.
الفرع: `feat/automatic-egypt-city-boundaries-2026-12-28`
HEAD الذي فُحص: `71cd4959df64db06e7c9216554fd8826366fa09a`

## 1) نتيجة الفحص

- تأكد وجود الفرع وHEAD المذكورين عبر GitHub.
- لا توجد GitHub Actions runs مرتبطة بدفع HEAD المذكور عند الفحص.
- لم يُعثر في المسارات المحددة للفحص على `supabase/config.toml` أو `supabase/seed.sql` أو `supabase/tests/database.test.sql` أو ملفات CI المقترحة `.github/workflows/ci.yml` و`.github/workflows/supabase.yml` و`.github/workflows/database-tests.yml`.
- `package.json` في جذر المستودع غير موجود في المسار الذي جرى فحصه.
- هذا لا يثبت عدم وجود إعداد بديل في مسار آخر؛ يلزم جرد كامل للشجرة قبل الحكم النهائي على كل أدوات الاختبار.

## 2) الاعتماديات التي ظهرت في ملفات الترحيل الموجودة

### ترحيل توزيع شركة التوصيل
`supabase/migrations/20261201210000_delivery_courier_dispatch.sql`
- يعتمد على `auth.users` و`public.organizations` و`public.service_requests` و`public.offers` و`public.memberships`.
- يعتمد على دوال الصلاحيات `private.has_org_role` و`private.is_org_member`.
- ينشئ `delivery_courier_presence` و`delivery_courier_assignments` و`delivery_assignment_events`، ويستخدم حالات الطلب والإسناد القائمة.

### ترحيل المسارات والتسعير
`supabase/migrations/20261202010000_delivery_routes_and_km_pricing.sql`
- يربط `delivery_route_details` مباشرة بـ `public.service_requests`.
- ينشئ قواعد تسعير مرتبطة بـ `public.organizations` ويحتاج دوال وصلاحيات التطبيق الموجودة.

### تسجيل المندوب ونقطة بداية الشفت
`supabase/migrations/20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql`
- يعتمد على `public.organizations` و`auth.users` ومجموعة دوال الصلاحيات والإدارة.
- ينشئ `courier_registration_codes` و`courier_start_assignments` و`courier_start_attendance` و`courier_start_reminder_log`.
- لا يجوز تعديل دلالات المصدرين الحاليين `platform/company` لإضافة مرسول؛ مرسول يحتاج كياناته المستقلة.

### مجموعات التشغيل
`supabase/migrations/20261206003428_courier_multi_zone_group_management.sql`
- ينشئ `courier_zone_groups` و`courier_operating_zones` و`courier_zone_group_members`.
- يعتمد على `auth.users` و`public.organizations`، ودوال إدارية خاصة.
- هذا النظام الحالي لا يُعاد استخدامه كجداول مرسول، ولا يُوسّع بقيمة جديدة دون قرار تصميم منفصل.

### الدفاتر وإثبات التسليم
- `20261201270000_delivery_finance_ledger_review.sql` يعتمد على `delivery_fee_settlements` و`courier_wallet_ledger` و`service_requests` و`organizations` ودوال الإدارة.
- `20261206033000_courier_per_order_earnings.sql` يقرأ دفتري `courier_wallet_ledger` و`platform_courier_wallet_ledger` الحاليين.
- `20261206010000_courier_private_handoff_proofs.sql` يعتمد على `storage.buckets` و`storage.objects` و`delivery_handoff_codes` و`delivery_handoff_proofs` ودفاتر/إسنادات المندوبين الحالية، ويستعمل `private.queue_maaref_notification`.

## 3) لماذا لا يكفي PostgreSQL فارغ الآن

الترحيلات التي فُحصت ليست تأسيسًا ذاتيًا؛ فهي تفترض وجود مخطط Supabase أساسي سابق، أدوار ومخططات `auth` و`storage`، وجداول عضويات وطلبات وعروض، ودوال صلاحيات خاصة، وامتدادات/وظائف مساعدة. تشغيلها على PostgreSQL فارغ أو صنع بدائل مختصرة لهذه الاعتماديات سيعطي اختبارًا مضللًا، وقد يخفي أخطاء RLS وقيود المفاتيح الخارجية.

كما يوضح `README.md` أن سجل الترحيلات المطبق في الإنتاج يجب مطابقته قبل أي تغيير، ويحذر من إعادة تشغيل `schema.sql` أو ترحيلات سبق تطبيقها. لذلك لا يجوز استخدام قاعدة الإنتاج كبيئة لإعادة التشغيل أو استنتاج مخططها من لقطة قديمة.

## 4) بوابة السماح قبل أول migration لمرسول

لا تُنشأ migration تشغيلية لمرسول قبل إغلاق جميع البنود التالية:

1. جرد شجرة المستودع والبحث عن كل ملفات migrations الأصلية وملفات schema/bootstrap وملفات إعداد Supabase وseed والاختبارات وسير CI.
2. استعادة تاريخ الترحيلات كاملًا من المستودع/تاريخه المعتمد، وتحديد نقطة تأسيس قابلة لإعادة البناء، لا اختيار ملفات متفرقة يدويًا.
3. تحديد نسخة Supabase المحلية/المعزولة المتوافقة مع الامتدادات والمخططات المستخدمة، وتشغيلها دون أي مفاتيح أو عناوين إنتاج.
4. إعادة تشغيل سجل الترحيلات الأصلي كاملًا بالترتيب على البيئة المعزولة، وتسجيل أول فشل وإصلاح مصدره فقط؛ لا اختراع DDL بديل.
5. إثبات أن جداول `auth` و`storage` والأدوار والامتدادات والدوال المساعدة ممثلة كما يتوقعها المشروع.
6. إضافة اختبارات تحقق من RLS وفصل الأدوار، بما فيها إثبات عدم وصول مسار مرسول إلى جداول ودفاتر مندوب معارف المباشر أو دفاتر شركات التوصيل العامة.
7. تشغيل CI على الفرع وحده باستخدام خدمة PostgreSQL/Supabase معزولة، دون أي أسرار إنتاج أو اتصال خارجي بقاعدة الإنتاج.

## 5) حدود هذا التدقيق

- لم تُشغّل أو تُعدّل أي قاعدة بيانات.
- لم تُطبّق أي migration، ولم تُنشأ جداول أو RPCs لمرسول.
- لم يحدث دمج إلى `main` أو نشر.
- لا يوجد ادعاء بأن migrations الحالية قابلة لإعادة التشغيل حتى يتم تنفيذ الاختبار المعزول فعليًا.
- نتيجة عدم وجود workflow run على HEAD تعني عدم وجود سجل تشغيل مرتبط بهذا الالتزام وقت الفحص، ولا تعني أن كل workflows بالمستودع معطلة.

## 6) الخطوة الفنية التالية

تنفيذ جرد كامل لمحتويات `supabase/` و`.github/workflows/` وتاريخ migrations، ثم بناء بيئة محلية/CI معزولة من ملفات المشروع الأصلية. بعد نجاح إعادة البناء فقط يبدأ إعداد migration مرسول مستقلة؛ وحتى ذلك الوقت تبقى ملفات مرسول في `supabase/proposals/` مواصفات غير تشغيلية.


## 7) تحديث الجرد الكامل بعد التدقيق الأولي

أظهر جرد Git الشجري الكامل (487 ملفًا) موارد اختبار لم تكن ظاهرة في الفحص الأول المحدود بالمسارات:

- `supabase/migrations/`: عدد 249 ملف ترحيل.
- `supabase/recovered-migrations/`: ثلاثة ملفات ترحيل مستعادة.
- `supabase/tests/`: عدد 89 ملف اختبار/fixture، منها 37 ملفًا في `fixtures/main-replay-bootstrap/`.
- `.github/workflows/`: عدد 19 سير عمل.
- لا يوجد `supabase/config.toml` committed؛ سير إعادة البناء ينشئ إعداد Supabase مؤقتًا باستخدام `supabase init`.
- لا يوجد `package.json` في جذر المستودع، لكن ذلك لا يمنع سير Supabase replay من تثبيت CLI وتشغيل الاختبارات المطلوبة.

## 8) مسار إعادة البناء المعزول الموجود

تم العثور على سير العمل:
`.github/workflows/main-delivery-promotion-replay.yml`

هذا السير ينشئ Supabase محليًا مؤقتًا، يضيف ملفات bootstrap من المصادر الأصلية/المراجعة إلى مجلد migrations داخل runner فقط، يعيد تسمية نسختين مكررتين داخل runner فقط، ثم ينفذ `supabase db reset --local` ويشغل اختبارات Auth/RLS والعزل والتزامن. لا يستخدم مفاتيح أو اتصال مشروع الإنتاج.

كان السير قبل التعديل يستهدف فرع الترقية فقط ويتوقع 227 ترحيلًا canonical. تم تحديثه على فرع العمل الحالي ليشمل هذا الفرع، وتحديث تحقق العدد إلى 249 ترحيلًا canonical و296 سجلًا إجماليًا بعد bootstraps المعزولة.

- الالتزام الذي فعّل السير: `f15dfbf7290fde304939e064710365e34e61fc44`.
- تشغيل GitHub Actions: `52406873637`، رقم التشغيل 568.
- الحالة عند آخر تحقق: `in_progress`؛ نجحت خطوات إعداد CLI واستعادة ملفات bootstrap وإعادة تسمية النسخ المكررة، ويجري الآن تشغيل Supabase المحلي المؤقت. خطوة `supabase db reset --local` لم تبدأ بعد، لذلك لا توجد نتيجة replay أو اختبارات ناجحة يمكن إعلانها.
- لا يُعد هذا التعديل أو التشغيل تطبيقًا لترحيلات على الإنتاج.

## 9) القرار الحالي

أصبح لدينا مسار مناسب لإعادة بناء قاعدة المشروع كاملة في بيئة Supabase محلية مؤقتة. الخطوة التالية هي انتظار نتيجة التشغيل رقم 568 ومراجعة أول فشل إن ظهر. لا تُنشأ migration مرسول تشغيلية قبل أن ينتهي replay بنجاح أو تُعالج أخطاؤه على الفرع المعزول.


## 10) متابعة التشغيل رقم 568

آخر تحقق من GitHub Actions:
- التشغيل `52406873637` ما زال `in_progress`.
- اكتملت 21 خطوة من أصل 43.
- الخطوة الحالية رقم 22: `supabase start --debug`، وما زالت قيد التنفيذ.
- لم تبدأ الخطوة التالية `supabase db reset --local --debug`، وبالتالي لم تبدأ إعادة تشغيل migrations ولم تُنفذ اختبارات Auth/RLS أو التزامن بعد.
- راجعت ملف workflow: إعادة البناء تستخدم Supabase محليًا، و`supabase db reset --local`، واختبارات SQL تنفذ عبر حاوية Docker المحلية. لم يظهر في هذا المسار أمر `supabase link` أو `db push` أو استخدام أسرار/عنوان مشروع الإنتاج.
- لا أعتبر بقاء خطوة بدء Supabase قيد التنفيذ نجاحًا؛ يلزم اكتمالها ثم نجاح reset والاختبارات.

القرار: الانتظار على نفس التشغيل ومراجعة سجلاته/نتيجته قبل أي DDL لمرسول. لا نطلق تشغيلًا ثانيًا متوازيًا لنفس إعادة البناء الثقيلة.
