# إعداد إشعارات منصة معارف

## ما الذي أصبح موجودًا

- مركز إشعارات داخل صفحات العميل ومقدم الخدمة والمندوب.
- تنبيه عند وصول طلب مناسب لمقدم الخدمة، وعند وصول عرض جديد لصاحب الطلب، وعند قبول/رفض العرض.
- تفضيلات مستقلة للإشعارات داخل التطبيق، وإشعارات الهاتف، وواتساب.
- اشتراكات Push لكل جهاز، مع حذف الاشتراك المنتهي تلقائيًا عند استجابة مزود الإشعارات بـ 404 أو 410.
- طابور إرسال قابل لإعادة المحاولة، مع سجل للحالات والأخطاء.

## 1) مفاتيح إشعارات الهاتف (Web Push)

افتح الملف `vapid-key-generator.html` داخل المشروع (سيعمل من موقع Pages بعد اكتمال نشره) من هاتفك أو الكمبيوتر واضغط «إنشاء مفاتيح جديدة». المفاتيح تُنشأ داخل المتصفح ولا تُرسل إلى خادم. ويمكن للمطورين بدلًا من ذلك استخدام:
```bash
npx web-push generate-vapid-keys
```

في Supabase Dashboard افتح Edge Functions ثم Secrets، وأضف:
- `MAAREF_VAPID_PUBLIC_KEY`: المفتاح العام الناتج.
- `MAAREF_VAPID_PRIVATE_KEY`: المفتاح الخاص الناتج. لا تضعه في GitHub أو ملفات الموقع.
- `MAAREF_VAPID_SUBJECT`: رابط موقعك الرسمي أو بريد إداري بصيغة mailto.

بعد ذلك افتح صفحة العميل أو مقدم الخدمة أو المندوب من رابط HTTPS، سجّل الدخول، وافتح «الإشعارات» ثم اضغط «تفعيل إشعارات الهاتف» واسمح للمتصفح بإظهارها. كل جهاز يحتاج تفعيلًا مستقلًا.

## 2) تشغيل عامل الإرسال المجدول

وظيفة `maaref-notification-dispatcher` منشورة باسم:
`/functions/v1/maaref-notification-dispatcher`

تم تفعيل امتداد `pg_net` في قاعدة البيانات، وامتدادا `pg_cron` و`supabase_vault` موجودان بالفعل. وظيفة الإرسال لا تقبل التشغيل المجدول إلا إذا وصلها مفتاح الخدمة السري نفسه عبر ترويسة Authorization، أو سر `MAAREF_DISPATCH_SECRET` اختياريًا.

بعد إدخال مفاتيح VAPID وأسرار WhatsApp التي تحتاجها، نفّذ في SQL Editor. استبدل فقط `YOUR_SUPABASE_SERVICE_ROLE_KEY` بمفتاح service_role من إعدادات مشروع Supabase. أدخل المفتاح داخل SQL Editor ولا ترسله في المحادثة أو تضعه في GitHub:

```sql
select vault.create_secret('https://llkxjglbxxsrhagjfhqx.supabase.co', 'maaref_project_url');
select vault.create_secret('YOUR_SUPABASE_SERVICE_ROLE_KEY', 'maaref_service_role_key');

select cron.schedule(
  'maaref-notification-dispatch-every-minute',
  '* * * * *',
  $$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name = 'maaref_project_url')
      || '/functions/v1/maaref-notification-dispatcher',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' ||
        (select decrypted_secret from vault.decrypted_secrets where name = 'maaref_service_role_key')
    ),
    body := '{"action":"dispatch"}'::jsonb
  );
  $$
);
```

هذا الجدول يشغّل عامل الإرسال كل دقيقة. راجع حالة الجدولة:
```sql
select * from cron.job where jobname = 'maaref-notification-dispatch-every-minute';
```
ولإيقافها:
```sql
select cron.unschedule('maaref-notification-dispatch-every-minute');
```

## 3) ربط WhatsApp Cloud API

أضف الأسرار التالية في Supabase Edge Functions Secrets:
- `META_WHATSAPP_ACCESS_TOKEN`: رمز وصول Meta طويل الأجل/مناسب للإنتاج.
- `META_WHATSAPP_PHONE_NUMBER_ID`: معرّف رقم WhatsApp Business API.
- `META_WHATSAPP_TEMPLATE_NAME`: اسم قالب الرسالة المعتمد في WhatsApp Manager.
- `META_WHATSAPP_TEMPLATE_LANGUAGE`: رمز اللغة المطابق للقالب، مثل `ar`.
- `META_GRAPH_VERSION`: إصدار Graph API مدعوم في تطبيق Meta لديك.
- `MAAREF_APP_BASE_URL`: عنوان الموقع المنشور، مع الشرطة المائلة النهائية إن أمكن.

قالب الرسالة الذي تتوقعه الوظيفة يحتوي على ثلاثة متغيرات نصية داخل Body:
1. عنوان الإشعار.
2. تفاصيل مختصرة.
3. رابط فتح الطلب أو العرض.

مثال نص القالب المقترح لإرساله إلى Meta للمراجعة:
```text
إشعار من منصة معارف: {{1}}
{{2}}
افتح معارف لمراجعة التفاصيل: {{3}}
```

يجب اعتماد القالب من Meta قبل استخدامه لإرسال إشعار يبدأ محادثة خارج نافذة خدمة العميل. لا يتم إرسال واتساب لأي مستخدم إلا بعد إدخال رقم بصيغة دولية وتفعيل مربع الموافقة الصريحة داخل مركز الإشعارات. إلغاء الموافقة يوقف الإرسال مستقبلًا. قد تفرض Meta رسومًا حسب فئة الرسالة والسوق.

## 4) اختبار ما قبل الإطلاق

- أنشئ طلبًا عامًا من حساب عميل.
- تحقق من ظهور إشعار في حساب مقدم خدمة مطابق، وليس في حساب غير مطابق.
- أرسل عرضًا من مقدم الخدمة وتحقق من وصول إشعار لصاحب الطلب.
- غيّر حالة العرض إلى مقبول أو مرفوض وتحقق من إشعار مقدم الخدمة.
- فعّل Push على هاتف Android، أغلق الصفحة، ثم أرسل حدثًا جديدًا وتحقق من وصول إشعار الهاتف.
- فعّل واتساب بعد اعتماد القالب واختبر رقمًا وافق صاحبه صراحة.
- راجع جدول `maaref_notification_jobs` للتأكد من حالات `sent` أو `skipped` أو `failed`.

## حدود الحالة الحالية

الكود وقاعدة البيانات وخدمة Edge Function جاهزة ومتصلة، لكن وصول Push بالخلفية وWhatsApp ليسا مؤكدين حتى تُضاف الأسرار ويُفعّل المجدول ويُعتمد قالب Meta وتُجرى اختبارات فعلية على أجهزة وأرقام حقيقية. تسجيل الدخول بالبريد وكلمة المرور لم يتغير، ولا يوجد OTP عبر الهاتف.

## 5) إشعارات Android الأصلية لتطبيقات الشركات

- حزم تطبيقات العميل واللاعب والمنشأة والمطعم ومقدم الخدمة تُضمّن الآن جسر Capacitor Local Notifications.
- بعد فتح APK، يضغط المستخدم «تفعيل إشعارات التطبيق» ويمنح إذن Android 13+؛ ينشئ التطبيق قناة «تنبيهات معارف» بصوت النظام واهتزاز.
- أحداث الإشعارات اللحظية التي تصل إلى مركز معارف أثناء تشغيل التطبيق تُحوّل إلى إشعار Android أصلي، بدل الاكتفاء بالتنبيه المرئي داخل صفحة الويب.
- هذا المسار لا يثبت وحده وصول الإشعارات بعد إغلاق التطبيق أو إيقافه قسرًا. إشعارات الخلفية الحقيقية لكل APK تحتاج Firebase Cloud Messaging، ملف Firebase Android خاصًا بحزمة التطبيق، وربط token بالجهاز والحساب، ثم اختبارًا على أجهزة حقيقية.
- لم تُضف مفاتيح Firebase أو ملفات google-services.json إلى المستودع، ولم تُجرَ تغييرات على Supabase أو قاعدة البيانات أو RLS. لذلك لا تعتبر إشعارات الخلفية عبر FCM مفعلة بعد.

قبل الإطلاق: اختبر منح الإذن، ظهور قناة التنبيه وصوتها، وصول إشعار أثناء فتح التطبيق، ثم اختبر FCM بعد اعتماد إعداد Firebase وحسابات الشركة الآمنة.

## 6) تجهيز جسر Firebase Cloud Messaging لتطبيقات Android

- أضيفت حزمة Capacitor Push Notifications إلى بناء أدوار Android الخمسة.
- يطلب الملف `maaref-fcm.js` إذن الإشعارات بعد ضغط المستخدم، ويبدأ تسجيل التطبيق لدى Firebase، ويستمع لنجاح أو فشل التسجيل واستقبال الرسائل والضغط على الإشعار.
- عند نجاح التسجيل يصدر التطبيق حدثًا محليًا باسم `maaref:fcm-token` يحتوي على `token` و`platform`. هذا الحدث نقطة تكامل فقط؛ لا يحفظ الرمز في قاعدة البيانات ولا يربطه بمستخدم أو شركة.
- لا يمكن الحصول على رمز FCM صالح قبل إضافة إعداد Firebase Android الصحيح لكل package name وإعداد مشروع Firebase. كما أن وصول الرسائل من الخادم يحتاج خدمة إرسال موثوقة وربط token بالحساب والدور والشركة.
- لا تُرسل رموز الأجهزة أو ملفات إعداد Firebase إلى مستودع عام. لم تُجرَ تغييرات على Supabase أو الجداول أو RLS.
- الحالة: جسر FCM مهيأ في كود APK، لكنه غير مُفعّل إنتاجيًا وغير مختبر على جهاز حقيقي حتى تكتمل ملفات Firebase والربط الخادمي.
