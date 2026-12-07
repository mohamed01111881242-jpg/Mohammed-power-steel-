# منصة المعارف

منصة عربية متعددة القطاعات تربط العملاء بمقدمي الخدمات والورش والشركات والمقاولين والمصانع والموردين والمطاعم وشركات التوصيل.

## حالة الجاهزية والتسليم

راجع [تقرير مراجعة الجاهزية الحية حتى 6 ديسمبر 2026](docs/PRODUCTION_READINESS_2026-12-06.md) قبل الإطلاق، وسجّل نتائج الاختبارات في [مصفوفة اختبار الإطلاق](docs/MAAREF_RELEASE_QA.md). التقرير الأقدم محفوظ للرجوع التاريخي فقط.

تابع [خطة إغلاق وتسليم المنصة](docs/MAAREF_RELEASE_CLOSURE_PLAN_2026-12-08.md) لمعرفة ما تم التحقق منه وما تبقى قبل التشغيل العام.

## الواجهات

- `index.html`: بوابة الدخول الرئيسية.
- `customer.html`: البحث عن الأنشطة، نشر الطلبات، متابعة العروض والتفاوض والتقييم.
- `provider.html`: تسجيل نشاط مقدم الخدمة، الطلبات المطابقة، إرسال العروض، متابعة التفاوض والاتفاقات.
- `business-tools.html`: إدارة قوائم المطاعم ومناطق تغطية شركات التوصيل.
- `admin.html`: لوحة إدارة المنصة (تتطلب حسابًا بصلاحية مدير المنصة).

## تسجيل الدخول الحالي

- العميل ومقدم الخدمة: إنشاء حساب بالبريد وكلمة مرور، أو الدخول عبر Supabase Auth `signUp` و`signInWithPassword`.
- لا تستخدم واجهات الدخول رمز OTP، ولا تحتاج إلى رقم هاتف أو SMS أو Twilio أو واتساب.
- إدارة المطاعم والتوصيل تستخدم نفس حساب مقدم الخدمة.
- المندوب يدخل بالبريد وكلمة المرور، ويجب أن يكون عضوًا في شركة توصيل قبل استقبال المهام.
- لوحة الإدارة تستخدم حساب المالك المعتمد فقط، وتتحقق من صلاحية الإدارة من قاعدة البيانات؛ لا يمكن لحساب جديد الحصول على صلاحية الإدارة بمجرد التسجيل.
- إذا كان تأكيد البريد مفعّلًا في Supabase، يؤكد المستخدم بريده من رابط الرسالة مرة واحدة، ثم يدخل بكلمة المرور دون OTP.

راجع `AUTH_SETUP.md` لخطوات الاختبار. إزالة OTP من الواجهات لا تغيّر إعداد Confirm email تلقائيًا في لوحة Supabase.

## الوظائف الموجودة في الكود

- ملفات أنشطة متعددة القطاعات، بما فيها المطاعم وشركات التوصيل.
- إنشاء نشاط وربط مالكه بعضوية `owner` عبر `create_organization_with_owner`.
- دليل عام للأنشطة المدرجة.
- نشر طلبات التنفيذ والتصنيع والتوريد والعمالة والمنتجات والوجبات والتوصيل.
- مطابقة الطلبات حسب القطاع والتخصص والمنطقة.
- إرسال عروض الأسعار وقبول/رفض العرض عبر إجراءات قاعدة بيانات محمية.
- جلسات تفاوض ورسائل خاصة/مشتركة واتفاقات تتطلب موافقة الطرفين.
- مساعد معارف العام والمفاوض الذكي عبر Supabase Edge Functions.
- إدارة أصناف المطاعم ومناطق التوصيل من `business-tools.html`، مع إعداد الإضافات الاختيارية لكل صنف.
- دليل العميل يعرض القطاعات الرئيسية منفصلة، ويتيح تصفية المطاعم حسب نوع المطبخ المعلن في تخصصات النشاط، وعرض قوائم الطعام والإضافات والكمية قبل تجهيز طلب الوجبة.
- ترحيل `20261201140000_restaurant_menu_addons.sql` يضيف الإضافات الاختيارية إلى أصناف المطاعم؛ يجب تطبيقه مع ترحيلات المطاعم السابقة قبل تفعيل هذه الوظائف على قاعدة الإنتاج.
- قواعد RLS لعزل بيانات الحسابات والأنشطة.

## ملاحظات مهمة قبل الإطلاق

- مصدر `ai-negotiator` موجود في `supabase/functions/ai-negotiator/`، كما يوجد مصدر `platform-assistant`. نجاح سير نشر الوظائف لا يغني عن اختبارهما بحسابات فعلية وصلاحيات مختلفة.
- يوجد مصدر `whatsapp-webhook` لاستقبال رسائل WhatsApp Business Cloud API، لكنه منفصل عن تسجيل الدخول. تكامل واتساب يحتاج أسرار Meta وربط Webhook واختبارًا فعليًا قبل اعتباره جاهزًا.
- لا توجد بوابة دفع إلكتروني مكتملة. لا يتم تحصيل الأموال أو تفعيل اشتراك بناءً على بيانات يرسلها المتصفح.
- بعض ترحيلات قاعدة البيانات الأحدث محفوظة في GitHub ولم يُؤكد تطبيقها على قاعدة الإنتاج. لا تعِد تشغيل `schema.sql` ولا تعِد تطبيق ترحيلات سبق تطبيقها؛ طابق سجل الترحيلات وخذ نسخة احتياطية قبل أي تغيير.
- يجب اختبار صلاحيات RLS بحساب عميل وحساب مقدم خدمة وحساب إدارة منفصلين.

## النشر

- يحتوي المستودع على GitHub Actions لنشر GitHub Pages وبناء نسخة Android APK.
- راجع إعدادات استبعاد مجلدات قاعدة البيانات والوظائف والوثائق من حزمة الموقع، ولا تضع مفاتيح `service_role` أو رموز WhatsApp أو مفاتيح OpenAI داخل ملفات الواجهة أو GitHub.
- لا تفترض أن بناء APK أو نشر صفحات الموقع يعني اكتمال اتصال قاعدة البيانات أو عمل كل الوظائف.

## قاعدة التشغيل

الذكاء الاصطناعي يساعد في المطابقة والتلخيص وتجهيز المقترحات. لا يبرم اتفاقًا ملزمًا ولا ينفذ قرارًا ماليًا دون موافقة أصحاب الصلاحية.


## Restaurant orders and linked delivery requests

A customer food-order submission creates two connected marketplace requests:
- A restaurant request (`food_order`) for the meal and selected options.
- A separate delivery request (`delivery`) linked through `parent_request_id`, so delivery providers can quote the delivery fee independently of the food price.

Delivery companies are matched only when they have an active `delivery_service_areas` entry for the request city and, when specified, the district. The database migration `20261201160000_link_food_orders_to_delivery_requests.sql` must be applied after the restaurant/delivery foundation migrations before this workflow is active in production.

The customer can review the restaurant offer and delivery offer separately. This does not yet implement automatic dispatch, payment collection, or automatic acceptance; the customer and provider still use the existing offer/approval flow.


## Private delivery handoff and customer map

For food orders and direct delivery requests, the customer form collects the recipient name, contact phone, detailed drop-off address, and a map pin (GPS location or manually entered coordinates). The exact handoff data is stored separately from the public request details.

The migration `20261201200000_secure_delivery_handoff_details.sql` creates the private handoff table and two authenticated RPCs:
- `save_delivery_handoff`: only a member of the customer organization can save or update the destination details.
- `get_delivery_handoff`: returns the recipient and map data only to the customer organization or a member of the delivery-company organization whose offer was accepted for that delivery request.

The assigned courier receives the customer's address, phone, an embedded OpenStreetMap preview, and a navigation link only after the courier confirms pickup. The delivery company portal does not receive the customer's private handoff details. Courier assignment and pickup-gated access are implemented in the subsequent hybrid-dispatch migration.

This is a static customer destination pin, not continuous driver tracking. Apply the migration and test the customer and accepted-provider roles before using it with real customer addresses.


## Hybrid delivery courier dispatch

The delivery workflow uses a company-controlled hybrid dispatch model:
- The platform ranks eligible company members using opt-in availability, recent GPS heartbeat, and active workload; a company owner/admin/manager makes the final assignment.
- A courier may hold at most two active tasks. The second task is subject to the company dispatch decision; route compatibility is not yet automatically calculated.
- Each assignment has a 45-second acceptance window. A courier can accept or decline from `courier.html`.
- Courier status transitions are server-validated: accepted → heading to pickup → picked up → heading to customer → delivered (or failed).
- Customer phone, exact address and map are withheld from the company portal and courier until the assigned courier confirms pickup. The customer can still access their own handoff details.
- The company dispatch screen is in `provider.html`; the courier task screen is `courier.html`.
- A courier must already be a member of the delivery-company organization. Company team membership/invitations are managed separately; this dispatch feature does not create accounts or memberships.
- The first dispatch ranking uses fresh opt-in location and workload. Exact nearest-courier routing needs pickup coordinates for each restaurant and route/distance services; live GPS refresh while working and push notifications are also future enhancements.
- Migration `20261201210000_delivery_courier_dispatch.sql` must be applied after `20261201200000_secure_delivery_handoff_details.sql` before these features work in production. The migration is committed to GitHub; it is not applied to the Supabase database by a GitHub commit.

## Standalone courier Android app

- The courier has a separate Android build workflow: `.github/workflows/build-courier-apk.yml`.
- The courier APK uses application ID `com.maaref.courier` and app name `معارف مندوب`; it is built separately from the main `com.maaref.platform` app.
- The courier APK packages `courier.html` as its own start screen and uses the same Supabase project/backend with courier-specific authenticated permissions.
- A successful GitHub Actions build uploads an installable artifact named `maaref-courier-android-apk`. Download it from the workflow run's Artifacts section; artifacts are retained for 14 days.
- This separate build does not publish the app to Google Play. It also does not apply database migrations or replace the required production database setup and role-based testing.


## AI operations center and human approval governance

- The owner dashboard includes an AI Operations Center for reviewing recent assistant activity and pending human approvals.
- `ai_action_log` stores privacy-minimized operational events; assistant prompts and generated replies are not stored in this log.
- `ai_action_approvals` stores pending/approved/rejected decisions with the approving administrator and timestamp.
- Row Level Security restricts log and approval reads to authenticated platform administrators. Anonymous users cannot read the records or execute the approval decision RPC.
- `decide_ai_action_approval` records an administrator's decision. Approval is not execution; sensitive business actions still require a separate, explicitly authorized execution workflow.
- The `platform-assistant` Edge Function records a minimal audit event after successful replies. Verify the AI provider secrets and run a signed-in end-to-end chat test before public launch.

## منظومة إشعارات معارف

- مركز إشعارات داخل بوابات العميل ومقدم الخدمة والمندوب من خلال `maaref-notifications.js`.
- إشعارات لحظية داخل الواجهة عبر Supabase Realtime، مع سجل خاص بكل مستخدم.
- اشتراكات Web Push لكل جهاز عبر `maaref-sw.js` و`maaref.webmanifest`.
- وظيفة `maaref-notification-dispatcher` لإرسال Push وWhatsApp Cloud API مع إعادة المحاولة وسجل حالة.
- الإشعارات الآلية: طلب جديد لمقدم الخدمة المطابق، عرض جديد للعميل، وتحديث قبول/رفض العرض لمقدم الخدمة.
- إشعارات WhatsApp اختيارية وتتطلب موافقة صريحة من المستخدم، وأسرار Meta، وقالبًا معتمدًا.
- إشعارات الهاتف في الخلفية تتطلب مفاتيح VAPID وتشغيل مجدول لعامل الإرسال.

راجع `docs/NOTIFICATIONS_SETUP.md` لإعداد الأسرار وامتدادات `pg_cron` و`pg_net` وربط Meta. وجود الكود أو ظهور مركز الإشعارات لا يعني أن الإرسال الخارجي أصبح فعالًا قبل إدخال الأسرار وتشغيل المجدول والاختبار على جهاز حقيقي.

## ذكاء النمو والفرص والتوسع الجغرافي — نطاق معتمد

- اعتماد ثلاثة مسارات ضمن خارطة المنتج: المفاوض الذكي، محرك الفرص التجارية لمقدمي الخدمات، والتوسع الجغرافي الذكي.
- المفاوض الذكي له أساس موجود في `supabase/functions/ai-negotiator/` وتدفقات التفاوض؛ ما زال يحتاج اختبارًا فعليًا بحسابات منفصلة قبل اعتباره جاهزًا للإنتاج.
- محرك الفرص التجارية والتوسع الجغرافي الذكي معتمدان كنطاق تطوير، وليسا وظيفتين مكتملتين أو منشورتين بعد.
- تفاصيل السلوك ومعايير القبول والخصوصية وترتيب التنفيذ في [وثيقة ذكاء النمو والفرص والتوسع الجغرافي](docs/MAAREF_GROWTH_INTELLIGENCE_SCOPE_2026-12-08.md).
- لن تُجرَ تغييرات إنتاجية أو migrations أو نشر وظائف دون التحقق من schema ومطابقة سجل migrations وموافقة منفصلة.
