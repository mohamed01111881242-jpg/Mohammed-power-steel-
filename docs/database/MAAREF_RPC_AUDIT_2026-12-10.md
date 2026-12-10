# تدقيق RPC شامل لواجهات معارف — 10 ديسمبر 2026

## النطاق والمنهج
- فحص قراءة فقط لملفات: `index.html`, `customer.html`, `provider.html`, `courier.html`, `bus.html`, `admin.html`, `city-admin.html`, `bus-admin.html`, `supervisor.html`, `business-tools.html`, `maaref-chat.js`, `maaref-notifications.js`.
- استخرج الفحص 209 أسماء RPC فريدة من 219 موضع استدعاء.
- تمت مطابقة أسماء الدوال مع مخطط `public` في مشروع Supabase الحالي، ثم فحص أسماء المعاملات الظاهرة في استدعاءات الواجهات مقابل `proargnames` للدوال الموجودة.
- الفحص لا ينفذ معاملات، ولا يختبر الصلاحيات بحسابات منفصلة، ولا يثبت نجاح رحلة المستخدم.

## النتيجة
| البند | العدد |
|---|---:|
| أسماء RPC الفريدة في الواجهات | 209 |
| موجودة في مخطط public | 198 |
| غير موجودة في مخطط public | 11 |
| مواضع استدعاء RPC | 219 |
| أزواج اسم الدالة/المعامل المفحوصة | 446 |

لم يظهر اختلاف في أسماء المعاملات للدوال الموجودة؛ كل أسماء المعاملات التي لم تُطابق تعود إلى الدوال الإحدى عشرة غير الموجودة.

## الدوال غير الموجودة في قاعدة الإنتاج
### بورصة العمل العامة — 9 دوال
- `create_maaref_worker_request`
- `get_organization_worker_preferences`
- `list_matching_maaref_worker_requests`
- `list_my_maaref_worker_request_responses`
- `list_my_maaref_worker_requests`
- `respond_to_maaref_worker_request`
- `set_maaref_worker_contact_consent`
- `set_maaref_worker_request_status`
- `upsert_organization_worker_preferences`

مصدرها الوحيد حاليًا هو المسودة `docs/drafts/MAAREF_PUBLIC_WORK_EXCHANGE.sql`. لذلك لا تعمل بورصة العمل العامة في قاعدة الإنتاج حتى الآن، رغم وجود الواجهات في فرع التطوير.

### نقطة استلام المطعم — دالتان
- `get_restaurant_pickup_location`
- `save_restaurant_pickup_location`

جدول `restaurant_pickup_locations` غير موجود أيضًا في قاعدة الإنتاج وفق الفحص السابق. توجد حماية توافق في واجهة أدوات النشاط حتى لا تظهر الميزة كأنها تعمل. لا تُفعّل قبل مراجعة migration الخاصة بها وتسوية سجل الترحيلات.

## ملاحظة صلاحيات anon
أظهر فحص مخطط public أربع دوال قابلة للتنفيذ من `anon`:
- `platform_feature_is_enabled`: قراءة حالة ميزة عامة.
- `record_platform_ad_event`: تسجيل حدث إعلان، وتستخدمها واجهة العميل.
- `set_subscription_grace_period` و`set_updated_at`: دالتا trigger وليستا واجهتي عمل مقصودتين.
الدوال الأربع ليست `SECURITY DEFINER`. لا يثبت ذلك ثغرة بمفرده؛ لكن يوصى بمراجعة منح EXECUTE للدوال trigger-only بعد التأكد من triggers التي تستخدمها، ثم سحب المنح المباشرة غير اللازمة عبر migration معتمد. لا تُجرَ تغييرات مباشرة على الإنتاج أثناء فجوة migration drift.

## القرار
1. إبقاء بورصة العمل العامة ونقطة استلام المطعم غير مفعّلتين إنتاجيًا حتى ترحيل SQL معتمد.
2. عدم تشغيل `db push` أو تطبيق migration منفردة قبل مطابقة سجل الإنتاج (238 سجلًا حيًا مقابل ملفات محلية غير مكتملة في آخر مراجعة موثقة).
3. تنفيذ اختبارات الصلاحيات والمعاملات بحسابات منفصلة في بيئة معاينة مستقلة.
4. إعادة هذا التدقيق بعد كل إصدار للتحقق من أسماء RPC والمعاملات والامتيازات.
