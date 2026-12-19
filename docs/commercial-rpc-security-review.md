# مراجعة أمن دوال معارف التجارية (قراءة فقط)

تاريخ المراجعة: 2026-12-20
المشروع: Supabase `llkxjglbxxsrhagjfhqx`
النطاق: جرد الدوال التجارية وفحص عينات محورية من تعريفاتها ومنح EXECUTE. لم تُنفذ أي كتابة على قاعدة البيانات.

## ملخص تنفيذي

- لوحة المالك التجارية تعتمد على مجموعة RPC في مخطط `public`، مع جداول البيانات في `commercial` ودوال مساعدة في `private`.
- الدوال المحورية التي فُحصت من جهة المالك تتحقق من `private.is_platform_admin()` قبل تنفيذ أعمال الإدارة.
- `commercial_tenant_dashboard` يشترط مستخدمًا مسجلًا، وعضوية نشطة بدور owner/admin داخل المستأجر نفسه، ثم يتحقق من سياسة `tenant.view_dashboard`.
- `commercial_tenant_branch_dashboard` يقيّد الوصول بعضوية مالك/مدير نشطة، وسياسة صلاحية، ورابط نشط بين الفرع/المطعم والمستأجر.
- `commercial_support_decide_assist` يقفل طلب المساعدة بـ `FOR UPDATE`، ولا يسمح إلا لمالك/مدير الشركة صاحبة الطلب بالموافقة أو الرفض، ويسجل القرار.
- `commercial_reseller_dashboard` يحدد الموزع من `auth.uid()`، ثم يزيل بيانات الشركات أو المنح من النتيجة إذا لم تسمح سياسات النطاق بعرضها.
- `commercial_public_tenant_storefront` متاحة للعامة عمدًا لعرض واجهة المتجر المنشورة فقط؛ يجب أن تظل البيانات العامة المنشورة وحدها قابلة للقراءة.

## تنبيهات Supabase الأمنية على مستوى المشروع

فحص Supabase الحالي أعاد:
- 4 دوال SECURITY DEFINER متاحة لدور `anon`:
  - `public.admin_list_notification_batches()`
  - `public.admin_search_notification_recipients(text)`
  - `public.admin_send_platform_notification(...)`
  - `public.commercial_public_tenant_storefront(text,text)`
- 303 دوال SECURITY DEFINER قابلة للتنفيذ من `authenticated` على مستوى المشروع. هذا رقم تحذيري إجمالي وليس إثباتًا أن جميعها ثغرات؛ يلزم تصنيفها بحسب الوظيفة والتحقق من حواجز الهوية والنطاق داخل كل دالة.
- حماية كلمات المرور المسربة غير مفعلة في إعدادات Auth.
- امتداد `pg_net` مثبت في مخطط `public` وفق الفحص.

رابط إرشاد Supabase لتحذير SECURITY DEFINER:
https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable

رابط حماية كلمات المرور:
https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection

## نتائج فحص عينات RPC التجارية

| الدالة | الحاجز الذي ظهر في التعريف |
|---|---|
| `commercial_owner_dashboard()` | `private.is_platform_admin()` |
| `commercial_owner_create_tenant(...)` | مالك المنصة، تحقق نوع المصدر والموزع النشط، إنشاء عضوية مالك |
| `commercial_owner_issue_license(...)` | مالك المنصة، تحقق السعر والحالة والتواريخ والمنتج/الخطة |
| `commercial_owner_set_access_policy(...)` | مالك المنصة، تحقق نوع الهدف ووجوده ومفاتيح الصلاحيات المسموح بها |
| `commercial_owner_set_support_staff(...)` | مالك المنصة، تحقق النطاق والمستوى ومجموعة القدرات |
| `commercial_tenant_dashboard(uuid)` | عضوية tenant نشطة بدور owner/admin وسياسة مشاهدة اللوحة |
| `commercial_tenant_branch_dashboard(uuid,uuid)` | عضوية owner/admin، سياسة إدارة المطاعم، ورابط فرع/مطعم نشط |
| `commercial_support_decide_assist(uuid,boolean)` | مالك/مدير المستأجر صاحب الطلب، قفل صف الطلب وتسجيل قرار |
| `commercial_reseller_dashboard()` | يحدد الموزع بواسطة المستخدم الحالي ويطبق سياسات إظهار الشركات والمنح |
| `commercial_public_tenant_storefront(text,text)` | قراءة عامة مشروطة بمستأجر نشط ونشر عام/دومين موثق |

## ما لم يثبت بعد

1. لم يتم اختبار كل 303 دالة SECURITY DEFINER عمليًا بهويات anon ومستخدم عادي ومالك منصة ومستخدم من مستأجر آخر.
2. لم يتم تدقيق جميع تعريفات الدوال التجارية؛ هذه مراجعة عينات محورية وليست شهادة أمن شاملة.
3. لم يتم اختبار تسرب البيانات عبر views أو RPCs المركبة أو Storage policies.
4. لم يتم تمكين حماية كلمات المرور المسربة؛ لم نغير إعدادات Auth.
5. لم يتم تعديل grants أو RLS أو أي تعريف دالة.

## خطة العمل التالية

1. جرد كل الدوال العامة SECURITY DEFINER وتصنيفها: مالك منصة، مستأجر، موزع، دعم، عامة، تشغيل داخلي.
2. إعداد مصفوفة اختبار لكل فئة: anon، authenticated بلا عضوية، عضو مستأجر A، عضو مستأجر B، موزع، دعم محدود، مالك منصة.
3. مراجعة الدوال التي لا تحتوي حواجز مناسبة قبل التفكير في أي تغيير grants.
4. التحقق من أن الدوال العامة تعرض بيانات المتجر المنشورة فقط.
5. إعداد اقتراح تغييرات منفصل للموافقة قبل أي تعديل في قاعدة البيانات.

## حدود التنفيذ

هذه الوثيقة تقرير تصميم/مراجعة فقط. لم تُنفذ migrations، ولم تتغير الجداول أو الدوال أو grants أو إعدادات Auth، ولم يتم دمج فرع التطوير في main.
