# منصة المعارف

منصة عربية متعددة القطاعات تربط العملاء بمقدمي الخدمات والورش والشركات والمقاولين والمصانع والموردين والمطاعم وشركات التوصيل.

## الواجهات

- `index.html`: بوابة الدخول الرئيسية.
- `customer.html`: البحث عن الأنشطة، نشر الطلبات، متابعة العروض والتفاوض والتقييم.
- `provider.html`: تسجيل نشاط مقدم الخدمة، الطلبات المطابقة، إرسال العروض، متابعة التفاوض والاتفاقات.
- `business-tools.html`: إدارة قوائم المطاعم ومناطق تغطية شركات التوصيل.
- `admin.html`: لوحة إدارة المنصة (تتطلب حسابًا بصلاحية مدير المنصة).

## تسجيل الدخول الحالي

الطريقة المعتمدة في واجهات العميل ومقدم الخدمة وإدارة المطاعم والتوصيل هي رمز تحقق من 6 أرقام عبر البريد الإلكتروني باستخدام Supabase Auth:

- إرسال الرمز: `auth.signInWithOtp({ email, options: { shouldCreateUser: true } })`
- تأكيد الرمز: `auth.verifyOtp({ email, token, type: 'email' })`
- لا يعتمد تسجيل الدخول الحالي على SMS أو Twilio أو واتساب.
- الهاتف وواتساب بيانات تواصل اختيارية وليسا وسيلة الدخول الحالية.

راجع `AUTH_SETUP.md` لضبط قالب البريد وSMTP وتهيئة روابط العودة. نجاح بناء الموقع لا يثبت وحده وصول رسائل OTP؛ يجب اختبار البريد على حسابات فعلية قبل الإطلاق العام.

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

The provider portal displays the customer's address, phone, an embedded OpenStreetMap preview, and a link to open navigation after the delivery offer is accepted. The accepted company's authorized organization members can currently access the handoff; assigning one named driver within a delivery company and live GPS tracking are separate future features.

This is a static customer destination pin, not continuous driver tracking. Apply the migration and test the customer and accepted-provider roles before using it with real customer addresses.
