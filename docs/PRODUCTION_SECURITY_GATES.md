# معايير اعتماد أمان الإنتاج — نتائج فحص 2026-12-29

Status: **مراجعة قراءة فقط. لا تغييرات إنتاج أو صلاحيات أو إعدادات Auth.**

## ملخص النتائج

### 1. SECURITY DEFINER

- فحص `public` وجد 330 دالة `SECURITY DEFINER`.
- 303 منها قابلة للتنفيذ بواسطة `authenticated`؛ هذا عدد تحذيرات lint وليس عدد ثغرات.
- دالة واحدة فقط قابلة للتنفيذ بواسطة `anon`: `commercial_public_tenant_storefront`. تمت مراجعة جسمها وتعرض بيانات المتجر المنشورة فقط.
- 51 دالة لا يظهر فيها `auth.uid()` أو `auth.jwt()`; 50 تستخدم مساعدات صلاحيات/عضوية/وصول، وواحدة هي واجهة المتجر العامة.
- لم تكتمل بعد مراجعة سلوكية لكل دالة من الـ303؛ أي دالة مالية أو إدارية حساسة يجب مراجعتها حسب دورها وقيودها.
- المانع المحدد المؤكد في هذه الجولة هو دوال حجوزات المندوب الثلاث ذات قيد البريد الثابت؛ راجع `docs/TEMP_COURIER_ADMIN_PERMISSION_REMEDIATION.md`.

### 2. جداول RLS دون سياسات

- فحص مباشر لقاعدة البيانات وجد جداول RLS بلا سياسات في عدة schemas، لكن ذلك لا يعني تلقائيًا انكشافها.
- من أصل 46 جدولًا في `public` بلا سياسات، لا يملك `anon` أو `authenticated` أي صلاحية جدول مباشرة (SELECT/INSERT/UPDATE) في العينة الكاملة؛ لذلك لا يستطيعان الوصول إليها عبر امتياز الجدول.
- جداول `commercial` بلا سياسات: لا يملك `anon` أو `authenticated` حتى USAGE على schema `commercial`.
- جداول `auth` و`storage` و`private` هي schemas خاصة/مدارة؛ لا نغيّر سياساتها لمجرد ظهور تحذير RLS.
- النتيجة: لا نضيف سياسات عامة لهذه الجداول؛ نراجع فقط أي جدول يجب أن يكون مكشوفًا بالفعل وننشئ له سياسة محددة حسب الحاجة.

### 3. كلمات المرور المسربة

- Security Advisor يؤكد أن حماية كلمات المرور المسربة غير مفعّلة.
- لم أغير إعداد Auth؛ لا توجد أداة متصلة في هذه الجلسة لتعديل هذا الخيار بأمان.
- خطوة الاعتماد: تفعيل Leaked Password Protection من إعدادات Auth في Supabase Dashboard، ثم اختبار التسجيل وتغيير كلمة المرور بحساب اختبار.

### 4. pg_net

- الامتداد `pg_net 0.20.4` مثبت في namespace `public`، ويستخدمه cron نشط لإرسال إشعارات معارف كل دقيقة.
- طابور الطلبات كان صفرًا عند الفحص، مع 360 استجابة محفوظة.
- توجد امتيازات افتراضية على schema `net`، لكن Supabase توضح أن `net` غير مكشوفة عبر Data API افتراضيًا وأن `anon`/ `authenticated` لا يتصلان مباشرة بقاعدة البيانات. لم نتمكن من قراءة إعداد Exposed schemas لهذا المشروع من واجهة الاتصال الحالية؛ يجب تأكيد عدم وجود `net` في Dashboard → API → Exposed schemas.
- لا تحذف الامتداد ولا تحاول REVOKE عشوائيًا؛ قد تتعطل مهمة الإشعارات أو webhooks. التفاصيل في `docs/PG_NET_SECURITY_REVIEW.md`.

## بوابات تمنع إعلان الإنتاج

1. إصلاح صلاحيات RPC المندوب على قاعدة محلية/مؤقتة واختبار مصفوفة الأدوار.
2. تفعيل حماية كلمات المرور المسربة واختبارها.
3. تأكيد أن `net` غير مكشوفة في Data API.
4. إعادة مراجعة الدوال الإدارية/المالية عالية التأثير؛ لا يُستنتج أمانها من كونها قابلة للتنفيذ بواسطة authenticated فقط.
5. اختبارات حقيقية بحسابات أدوار منفصلة، ثم Android فعلي للإشعارات.

لم يتم نشر أو دمج أو تغيير قاعدة الإنتاج خلال هذا الفحص.


## Recheck — 2026-12-29 14:20 UTC

- Security Advisor was re-run against the active production project. It still reports 303 `SECURITY DEFINER` functions executable by `authenticated`, one `anon`-executable `SECURITY DEFINER` endpoint (`public.commercial_public_tenant_storefront`), one `pg_net`-in-public warning, and leaked-password protection disabled. These are lint findings requiring contextual review, not 303 confirmed vulnerabilities.
- The public storefront RPC was inspected again: it requires exactly one of a public slug or verified custom host, selects only active/licensed tenants with public branding enabled, and returns listed restaurant/menu data. Its anonymous execution is consistent with its public-storefront purpose; retain as intentional only while that contract remains true and the function is regression-tested.
- The three temporary-courier admin RPCs were re-inspected in production and still contain the legacy fixed-email check. The proposed permission-based replacement has **not** been applied to production. The disposable migration chain and dedicated delegated-permission runtime test now pass on PR #57 head `b5b14912194ffd9c26e0dba1cf0c45b877ea6437` in run [52539148163](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52539148163); owner login-first Playwright also passes in [52539147966](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52539147966).
- A direct read-only catalog check counted 73 RLS-enabled tables without policies across schemas. For the 46 such tables in `public`, none had direct `SELECT` or `INSERT` privileges for `anon` or `authenticated`; the 26 `commercial` tables similarly had no client grants and the schema has no client USAGE. Other no-policy findings are in managed/private schemas. This supports default-deny behavior for these findings; it is not a substitute for checking each exposed API path.
- Performance Advisor still reports 170 unindexed foreign keys, 114 unused indexes, one table without a primary key, and 24 tables with multiple permissive policies. Treat these as prioritized review/optimization items; do not add indexes or rewrite policies blindly without workload and behavior tests.
- The PostgREST exposed-schema setting could not be read from project metadata (the setting query returned null). `net` exposure remains unconfirmed; do not move or drop `pg_net`, change grants, or modify cron until the Dashboard → API → Exposed schemas setting is checked. The notification cron uses `net.http_post`.
- No production settings, grants, policies, extensions, cron jobs, or data were changed in this recheck.


## Recheck — 2026-12-29 14:42 UTC

- Supabase project status: `ACTIVE_HEALTHY` (Postgres 17.12). The recheck was read-only.
- Security Advisor still reports 303 authenticated-executable `SECURITY DEFINER` functions, one anonymous-executable endpoint (`public.commercial_public_tenant_storefront`), one `pg_net`-in-public warning, and leaked-password protection disabled. These are findings for contextual review, not proof that every listed function is vulnerable.
- RLS-without-policy remains 73 tables. Keep the previous privilege check interpretation: no-policy alone does not establish client exposure; do not add blanket policies.
- Performance Advisor currently reports 170 unindexed foreign keys, 114 unused indexes, one table without a primary key (`public.maaref_conversation_participants`), and 24 tables with multiple permissive policies. No indexes or policies were changed; prioritization needs workload evidence and regression tests.
- The public storefront endpoint remains the sole `anon` SECURITY DEFINER finding. Retain only as an intentional public endpoint while its slug/verified-host, active/licensed tenant, and published-content restrictions remain enforced and tested.
- Outstanding manual gates are unchanged: enable leaked-password protection in Supabase Auth settings and test it; verify `net` is absent from Dashboard → API → Exposed schemas. Do not move `pg_net` or alter grants/cron until exposure and notification dependencies are verified.
- No production data, schema, grants, policies, Auth settings, extensions, or cron jobs were changed.
